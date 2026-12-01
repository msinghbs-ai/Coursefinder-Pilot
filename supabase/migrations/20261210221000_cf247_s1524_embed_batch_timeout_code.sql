-- CF-247 s1524 (S1-Build; IQ-00676, Platform Admin via SS-Programme-Control 1 Dec 2026 23:42 AEDT: "portal_search_embed batch 25 -> 10 + SQL_57014_TIMEOUT
-- error-field fix").
-- 1. Every portal_search_embed run fails its 25 items: the worker's save call (public.svc_portal_search_embed_record) is cancelled at the 8 s request limit
--    (57014). Measured: a warm vector update costs 18 ms a row (both HNSW indexes), but saves average 1.5 s and peak at 7.9 s while the heavy scheduled
--    jobs load the disk. The setting portal_search.embed_batch goes 25 -> 10 (its range starts at 5 instead of 20), so a save stays well inside the limit.
-- 2. The outcome code missed this time-out: the worker reports it in detail.stop, not detail.error, so the run was coded PARTIAL_FAILURE. The ledger trigger
--    now passes detail.stop to the rule as well (security.mode_outcome_code_v1 unchanged); rows since s1516 went live are recomputed.
-- G1: no job. G2: the batch stays a setting (range widened, value changed with its reason logged). G3: not the consumer API; 75/48 checked.
-- Locks and cron checked. Nothing dropped or deleted.
-- Replaces: security.mode_outcome_classify_v1 (s1519; adds detail.stop).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the setting and trigger function edits

create temp table s1524_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows;

do $s$
declare v_before jsonb := (select value from pipeline.platform_toolset_settings where toolset_key = 'portal_search' and key = 'embed_batch');
        v_reason text := 'CF-247 s1524 (IQ-00676, Platform Admin 1 Dec 2026 23:42 AEDT): every embed save of 25 items hit the 8 s request limit (57014); 10 keeps a save inside it';
        v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if v_before is null then raise exception 'pre-check: portal_search.embed_batch missing'; end if;
  update pipeline.platform_toolset_settings set min_value = 5, value = to_jsonb(10), reason = v_reason, updated_at = now()
   where toolset_key = 'portal_search' and key = 'embed_batch';
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('toolsets', 'setting', 'portal_search.embed_batch', jsonb_build_object('before', v_before, 'after', 10, 'min_value', 5, 'reason', v_reason, 'via', 'CF-247 s1524 migration'), null);
end $s$;

create or replace function security.mode_outcome_classify_v1() returns trigger
language plpgsql set search_path to ''
as $f$
-- CF-247 s1516, s1519, s1524: BEFORE INSERT OR UPDATE on pipeline.mode_outcome_ledger; the codes follow the row as it stands; the error text is the
-- worker's detail.error and, where it reports there, detail.stop
declare c text[];
begin
  c := security.mode_outcome_code_v1(new.status, new.outcome, new.failed, nullif(concat_ws(' ', new.detail->>'error', new.detail->>'stop'), ''), new.hold_reason);
  new.gate_code := c[1]; new.next_action := c[2]; new.remediation_owner := c[3];
  return new;
end $f$;
comment on function security.mode_outcome_classify_v1() is 'CF-247 s1516, s1519 and s1524: BEFORE INSERT OR UPDATE trigger of pipeline.mode_outcome_ledger: gate_code, next_action and remediation_owner from security.mode_outcome_code_v1 on the row''s status, outcome, failures, error (detail.error and detail.stop) and hold reason.';

update pipeline.mode_outcome_ledger l set gate_code = c.k[1], next_action = c.k[2], remediation_owner = c.k[3]
  from (select m.id, security.mode_outcome_code_v1(m.status, m.outcome, m.failed, nullif(concat_ws(' ', m.detail->>'error', m.detail->>'stop'), ''), m.hold_reason) k
          from pipeline.mode_outcome_ledger m where m.run_at >= '2026-12-01 10:15:00+00') c  -- fixed: s1516 live time, one-off recompute window
 where l.id = c.id and l.gate_code is distinct from c.k[1];

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1524_before;
  if (select (value #>> '{}')::int from pipeline.platform_toolset_settings where toolset_key = 'portal_search' and key = 'embed_batch') <> 10 then raise exception 'post-check: embed batch'; end if;
  if exists (select 1 from pipeline.mode_outcome_ledger where mode = 'portal_search_embed' and run_at >= '2026-12-01 10:15:00+00'  -- fixed: s1516 live time
              and detail->>'stop' ilike '%statement timeout%' and gate_code is distinct from 'SQL_57014_TIMEOUT') then raise exception 'post-check: an embed time-out is not coded 57014'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
end $post$;
