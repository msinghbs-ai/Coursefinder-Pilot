-- CF-247 s2227 Dispatch-PageTextBusySetBased (P0; named by COORD-S1 under item 2 of 26 Dec 2026, release 365 §1, recorded in
-- V743-DECISION-AUTHORITY.md under 28 Dec 17:18; S1-Build P0 FOUND 28 Dec 19:21). General dispatch engine; no catalogue value
-- (no university, address, code, amount or date); no setting, job or schedule added or changed.
--   * Cause: cron job 417 (group A, security.rollup_tick_v1) has failed on its statement timeout at every firing since 28 Dec 18:05.
--     The workflow dispatcher's reading stage calls security.page_text_ensure_v1 with every copy a run fetched; its "in flight" check ran
--     once for each copy, and each run scanned every pipeline.reader_job_manifests row (no index serves `items @> …`): about 167 ms a copy,
--     so about 119 s for a run of 711 copies, which met the timeout at the same line every firing and rolled back the whole group.
--   * Now: the unfinished page_text_v1 manifests of the wait window are read once (materialised), and each copy is tested against that
--     small set with the same containment test. Same filter (route, unfinished or not yet claimed job, wait window from the same setting
--     reader.page_text_ensure_wait_minutes), same test (`items @> [{evidence_id}]`), same order, same counts, same return shape.
--     Measured read-only on the same 712 copies: about 0.1 s in all, same answer.
--   * Not changed: which copies need a reading (the first query, s1911), failed readings counted not resent, the p_max cut after the check,
--     the submit call and its refusal handling, the return keys. No row is written, withdrawn or moved by this migration.
-- Live definition replaced (read 28 Dec 2026 21:25 AEDT; the migration stops if it differs):
--   security.page_text_ensure_v1(uuid,uuid[],text,integer)  prosrc md5 8df732c9e700615d9672995e7fa8de6c  (functiondef md5 616165d5; new body md5 4de55436c0f1cdb2261bed8bc959cbd7)
-- G3 untouched (no consumer object). Nothing dropped or deleted. No temporary objects. No table.
-- Replaces: the per-copy in-flight scan of security.page_text_ensure_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2227-page-text-busy-set-based-contract.spec.mjs; rolled-back database test supabase/tests/s2227_page_text_busy_set_based.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function change

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.page_text_ensure_v1(uuid,uuid[],text,integer)'::regprocedure;
  if v is distinct from '8df732c9e700615d9672995e7fa8de6c' then raise exception 's2227: security.page_text_ensure_v1 is not the body read (%)', v; end if;
  perform set_config('s2227.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2227.build_key', security.d74_build_key_v1(), true);
  perform set_config('s2227.cron', (select count(*)::text from cron.job where active), true);
end $guard$;

CREATE OR REPLACE FUNCTION security.page_text_ensure_v1(p_provider uuid, p_evidence uuid[], p_reason text, p_max integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_need uuid[]; v_flight integer := 0; v_failed integer := 0; v_send uuid[]; v_sub jsonb; v_err text;
begin
  if coalesce(cardinality(p_evidence), 0) = 0 or coalesce(p_max, 0) <= 0 then return jsonb_build_object('submitted', 0, 'in_flight', 0, 'failed', 0); end if;
  -- the copies with no reading of any outcome on their bytes; failed readings are counted, not sent again
  select coalesce(array_agg(x.id order by x.captured_at desc nulls last, x.id) filter (where not x.tried), '{}'),
         count(*) filter (where x.tried)
    into v_need, v_failed
    from (select distinct e.id, e.captured_at,
                 exists (select 1 from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1'
                           and r.evidence_sha256 is not distinct from e.content_hash and r.status <> 'ok') tried  -- CF-247 s1911: failed readings stay counted
            from pipeline.evidence_artifacts e
           where e.id = any (p_evidence) and e.storage_path is not null and e.content_hash is not null
             and not exists (select 1 from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok'
                               and r.evidence_sha256 is not distinct from e.content_hash
                               and security.page_text_complete_v1(e.id, e.content_hash))) x;  -- CF-247 s1911: a reading cut short is read once more
  -- in flight: an unfinished page_text_v1 job of the wait window holds the copy
  -- CF-247 s2227: the unfinished manifests of the window are read once, then each copy is tested against that set (was one scan a copy)
  with busy_m as materialized (
    select m.items from pipeline.reader_job_manifests m left join pipeline.reader_jobs j on j.id = m.job_id  -- CF-247 s2134: not yet claimed is in flight too
     where m.route = 'page_text_v1' and j.finished_at is null
       and coalesce(j.created_at, m.created_at) >= now() - make_interval(mins => security.pipeline_num_v1('reader.page_text_ensure_wait_minutes', 30)::integer))
  select coalesce(array_agg(n.id order by n.o) filter (where not n.busy), '{}'), count(*) filter (where n.busy)
    into v_send, v_flight
    from (select u.id, exists (select 1 from busy_m b where b.items @> jsonb_build_array(jsonb_build_object('evidence_id', u.id))) busy, u.o
            from unnest(v_need) with ordinality u(id, o)) n;
  v_send := v_send[1:p_max];
  if cardinality(v_send) > 0 then
    begin
      v_sub := public.svc_ondemand_submit_v1(p_provider, 'page_text_v1', v_send, null, null, null, coalesce(nullif(btrim(p_reason), ''), 'page text first (v7.2 E8)'));
    exception when others then
      v_err := left(sqlerrm, 200); v_send := '{}';
    end;
  end if;
  return jsonb_build_object('submitted', coalesce(cardinality(v_send), 0), 'in_flight', v_flight, 'failed', v_failed,
                            'jobs', coalesce(v_sub->'jobs', '[]'::jsonb), 'refused', v_err);
end $function$
;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.page_text_ensure_v1(uuid,uuid[],text,integer)'::regprocedure) is distinct from '4de55436c0f1cdb2261bed8bc959cbd7' then
    raise exception 's2227: security.page_text_ensure_v1 is not the body written'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2227.validator_md5', true) then
    raise exception 's2227: the validator qualified set moved'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s2227.build_key', true) then
    raise exception 's2227: the D74 build key moved'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2227.cron', true) then
    raise exception 's2227: the active jobs moved'; end if;
end $post$;
