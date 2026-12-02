-- CF-247 s1536 (S1-Build, 2 Dec 2026; Platform Admin prompt 16:26 AEDT "AER Gridlock v3: Priorities 1, 4 & 6"; basis admin
-- docs/platform/aer/2026-12-02-aer-gridlock-assessment-v3.md, snapshot 15:45 AEDT). Priority 5 (heading-scoped identity) is not in this change.
-- Nothing here admits, approves, withdraws or deletes an entry requirement or a Layer 4 item. The admission bar (0.8, 8-character quote,
-- zero false positives) and every gate are unchanged. No paid discovery.
--
--   1. Priority 1, the 318 unlinked active_rows_exist items (read-only investigation 16:27 to 16:45 AEDT):
--      a. security.aer_e13_recover_v1 read its universities from aer.e13_recover_providers, a list of 161 provider ids written once on
--         13 Nov 2026, while that setting's recorded reason is "E13 recovery for every provider with a held course read". 149 of the 318 are
--         eligible for a corrected read but their university joined after 13 Nov. New setting aer.e13_recover_every_provider (1, that reason)
--         makes the scope every provider with a held read (the Dynamic Lookups standing rule: no list written into a rule). 0 returns to the list.
--         The daily (aer.e13_recover_daily_max) and pilot (aer.e13_recover_total_max) allowances are unchanged.
--      b. Run 749's "31 candidates, room 38, 0 asked" is not a fault: all 31 are refused by security.aer_recovery_rule_v1 (15 a manual lock on
--         the course URL, never bypassed; 16 a Human input needed item waiting for a person). The refusals were not recorded, so the run looked
--         silent. The run now returns each refusal reason with its count (held), the bound that stopped it (bounded, computed but never
--         returned before) and silent = true only when candidates and room exist, nothing was asked and no reason was recorded.
--      c. pipeline.aer_replacement_routes and security.aer_replacement_route_v1: every waiting course read whose latest machine decision is
--         active_rows_exist and that no replacement request names gets a route, one by one: waiting_e13 (eligible; E13 raises the request
--         within its allowances) or held with the recovery rule's own reason (manual_lock, waits_for_person, no_stored_copy, ready_for_review,
--         person_decides_rows, outside_e13_scope, e13_off, e13_refused). Linked and settled items stay as history. Lane aer-replacement-routing (hourly, the
--         existing coverage-lane dispatcher; no cron job). Run once here, so no item is left unlinked without a reason.
--   2. Priority 6, the 113 replacement requests still 'requested' (11 to 27 Nov): every one names a corrected read that failed after its last
--      try (HTTP 403 key limit, output truncated, page longer than entry.course_page_chars, no answer). security.aer_supersession_settle_v1
--      settled only reads that were skipped or gone, never failed ones. It now also settles a failed read once it is
--      aer.supersession_failed_settle_hours old, as refused, through security.aer_read_supersession_close_v1 and the D-R2 guard (one record at a
--      time, each with its own reason; history kept; no record deleted). 111 old items were already settled in Layer 4 (reconcile, decided
--      before): their reason says so, which the E13 not-read pattern counts as not read, as today. Run once here.
--   3. Alerts (pipeline.queue_watch rows; the existing queue watch job raises the Platform health issue and the alert):
--      aer_replacement_requests: a request still 'requested' after aer.replacement_request_alert_hours (24) with none of them closed in the
--      window is Stuck. aer_e13_recovery: the latest scheduled run had candidates and room and asked nothing; Paused (no alert) when every
--      candidate has a recorded reason, Stuck (alert) when the run was silent.
--   4. Priority 4, AER title identity (alias D-A1, live since 10 Nov 2026):
--      a. security.aer_course_outcomes_build_v1 marked the 35 courses that now pass AER title identity as identity_unresolved ("identity basis
--         exact_title is not accepted"), because it checked only security.coverage_identity_allowed. It now also accepts
--         security.aer_title_identity_courses_v1 (the set the scheduled reading population already uses), so the hourly outcome job re-evaluates
--         them. Reading stays gated by the population rules: 30 are at hidden providers and 3 at providers that are not AER-eligible (provider
--         policy, not changed here); 2 are eligible and their stored copies were read by the deterministic reader (not_admitted).
--      b. pipeline.aer_identity_revalidations and security.aer_identity_revalidate_v1: each course with active entry requirements bound by a
--         title basis that fails both AER title identity and AER sibling page identity is checked on its own and listed for a person
--         (needs_person). Its rows are kept: nothing is withdrawn automatically. public.admin_aer_identity_revalidation_decide_v1 records a
--         person's decision (confirmed or disputed) only. Lane aer-identity-revalidation (hourly; no cron job) builds it.
--      c. The 430 "course pages found" no-source findings: security.aer_no_source_route_v1 now counts a course page that passes AER title
--         identity as matched, and its wording no longer asks for a Platform Admin decision on title matching. The no_source root cause and its
--         open course_pages_unconfirmed findings drop "(needs D-A1)".
--   5. Reporting rules (assessment v3): security.aer_gridlock_report_v1 and public.admin_aer_gridlock_report_v1 (rank 4): pending items only,
--      the latest machine row per review item (created_at desc, id desc), distinct course counts, course and matrix tables kept apart,
--      overlapping refusal reasons labelled as such, and the AEDT snapshot time.
-- Changed definitions are edited in place from their live text (md5-guarded; each edited fragment must occur exactly once), except
-- security.aer_supersession_settle_v1, which is written out.
-- G3 75/48 untouched; manual locks read, never changed; active cron unchanged (two lanes on the existing dispatcher).
-- Replaces: security.aer_e13_recover_v1 (scope and reporting), security.aer_supersession_settle_v1 (failed reads), security.aer_course_outcomes_build_v1
--           (identity), security.aer_no_source_route_v1 (count and wording); nothing is retired.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the additive DDL

-- 0. guard: the definitions this change edits are the ones read on 2 Dec 2026 16:40 AEDT
do $$
declare v jsonb := jsonb_build_object(
  'security.aer_e13_recover_v1(boolean)', 'f9039d85ee6f7c2514003297ff7b583b',
  'security.aer_supersession_settle_v1()', 'cc84590ab68c5e3b97df73b25b77c8cb',
  'security.aer_course_outcomes_build_v1(text)', '7576ba089273f52f106c03cddbc06c5c',
  'security.aer_no_source_route_v1()', '4819e5cb8a6228af6baa33a8ca0e7206');
  k text;
begin
  for k in select jsonb_object_keys(v) loop
    if md5(pg_get_functiondef(k::regprocedure)) <> v->>k then
      raise exception 's1536: % differs from the definition this change edits (md5 %)', k, md5(pg_get_functiondef(k::regprocedure));
    end if;
  end loop;
end $$;

-- an in-place edit: each fragment must occur exactly once in the live text
create or replace function pg_temp.s1536_edit(p_def text, p_old text[], p_new text[]) returns text language plpgsql as $f$
declare i int; v text := p_def;
begin
  for i in 1 .. cardinality(p_old) loop
    if (length(v) - length(replace(v, p_old[i], ''))) / length(p_old[i]) <> 1 then
      raise exception 's1536: fragment % does not occur exactly once', i;
    end if;
    v := replace(v, p_old[i], p_new[i]);
  end loop;
  return v;
end $f$;

-- 1. settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'aer.e13_recover_every_provider', 'Entry requirements: E13 recovery for every provider with a held course read',
   '1: E13 recovery reads again every eligible held course read, whatever its university. 0: only the universities in aer.e13_recover_providers. The daily and pilot allowances apply either way.',
   'number', to_jsonb(1), 0, 1, 'switch', 1465, 'Entry requirements', 'security.aer_e13_recover_v1, security.aer_replacement_route_v1',
   'CF-247 s1536: Platform Admin 13 Nov 2026 09:30 "E13 recovery for every provider with a held course read" (the list written that day missed 149 eligible reads)'),
  ('pipeline', 'aer.supersession_failed_settle_hours', 'Entry requirements: settle a failed corrected read after',
   'A replacement request (D-R2) whose corrected read failed after its last try is closed as refused, with the reader''s reason, once the failure is this old.',
   'number', to_jsonb(24), 1, 720, 'hours', 1466, 'Entry requirements', 'security.aer_supersession_settle_v1',
   'CF-247 s1536 (AER gridlock v3 priority 6: 113 requests left requested by failed reads)'),
  ('pipeline', 'aer.replacement_request_alert_hours', 'Entry requirements: alert on a replacement request still open after',
   'The queue watch raises a Platform health issue when a replacement request (D-R2) is still requested this long and none of them closed in its window.',
   'number', to_jsonb(24), 1, 720, 'hours', 1467, 'Entry requirements', 'pipeline.queue_watch aer_replacement_requests',
   'CF-247 s1536 (AER gridlock v3 priority 6: request age alert)')
on conflict (toolset_key, key) do nothing;

-- 2. E13 recovery: every provider with a held read; each refusal recorded
do $$
declare d text := pg_get_functiondef('security.aer_e13_recover_v1(boolean)'::regprocedure);
begin
  execute pg_temp.s1536_edit(d, array[
$o1$v_prov text[] := security.pipeline_list_v1('aer.e13_recover_providers', '[]'::jsonb); v_total int := security.pipeline_num_v1('aer.e13_recover_total_max', 40)::int; v_all int;$o1$,
$o2$when cardinality(v_prov) = 0 then 'no university is in the pilot (aer.e13_recover_providers)'$o2$,
$o3$and co.provider_id::text = any (v_prov)$o3$,
$o4$    continue when coalesce((v_seen->>r.provider_id::text)::int, 0) >= v_per;
    continue when not coalesce((security.aer_recovery_rule_v1(r.id)->>'eligible')::boolean, false);$o4$,
$o5$'estimate_usd', round(v_n * v_cost, 4), 'items', v_asked, 'skipped', v_skip);$o5$
  ], array[
$n1$v_prov text[] := security.pipeline_list_v1('aer.e13_recover_providers', '[]'::jsonb); v_total int := security.pipeline_num_v1('aer.e13_recover_total_max', 40)::int; v_all int;
        -- s1536: every provider with a held course read (Platform Admin 13 Nov 2026 09:30), not a list written once; every refusal is recorded
        v_every boolean := security.pipeline_num_v1('aer.e13_recover_every_provider', 0) >= 1; v_held jsonb := '{}'::jsonb; v_rule jsonb; v_key text;$n1$,
$n2$when cardinality(v_prov) = 0 and not v_every then 'no university is in the pilot (aer.e13_recover_providers)'$n2$,
$n3$and (v_every or co.provider_id::text = any (v_prov))$n3$,
$n4$    if coalesce((v_seen->>r.provider_id::text)::int, 0) >= v_per then
      v_key := 'the per-university limit of this run (aer.e13_recover_per_provider)';
      v_held := jsonb_set(v_held, array[v_key], to_jsonb(coalesce((v_held->>v_key)::int, 0) + 1));
      continue;
    end if;
    v_rule := security.aer_recovery_rule_v1(r.id);
    if not coalesce((v_rule->>'eligible')::boolean, false) then
      v_key := regexp_replace(coalesce(nullif(v_rule->>'why', ''), nullif(v_rule->>'next_action', ''), 'not eligible for a corrected read'), 'item [0-9]+', 'item N', 'g');
      v_held := jsonb_set(v_held, array[v_key], to_jsonb(coalesce((v_held->>v_key)::int, 0) + 1));
      continue;
    end if;$n4$,
$n5$'estimate_usd', round(v_n * v_cost, 4), 'items', v_asked, 'skipped', v_skip,
                            'held', v_held, 'bounded', v_bounded, 'every_provider', v_every,
                            'silent', (v_cand > 0 and v_room > 0 and v_n = 0 and v_held = '{}'::jsonb and v_skip = '[]'::jsonb and v_bounded is null));$n5$
  ]);
end $$;

-- 3. D-R2 settle: a corrected read that failed after its last try is settled too (one record at a time, through the guard)
create or replace function security.aer_supersession_settle_v1()
returns integer language plpgsql security definer set search_path = '' as $function$
-- s1536 (AER gridlock v3 priority 6): a read that failed after its last try is settled as refused once it is aer.supersession_failed_settle_hours old
-- (113 requests of 11 to 27 Nov were left 'requested' because only skipped or missing reads were settled). The reason names the reader's error and,
-- when the old Layer 4 item is no longer pending, how it was settled there. Each record moves once, through the D-R2 guard; none is deleted.
declare r record; v_n int := 0;
        v_failed interval := make_interval(hours => security.pipeline_num_v1('aer.supersession_failed_settle_hours', 24)::int);
begin
  for r in select s.id, e.id e_id, e.state e_state, e.reason, e.attempts, i.status old_status,
                  (select ls.mode || coalesce(': ' || ls.reason, '') from pipeline.layer4_supersessions ls
                    where ls.item_id = s.old_item_id and ls.reversed_at is null order by ls.at desc limit 1) settled_by
             from pipeline.aer_read_supersessions s
             left join pipeline.field_enrich_items e on e.id = s.enrich_item_id
             left join pipeline.layer4_review_items i on i.id = s.old_item_id
            where s.state = 'requested' and s.enrich_item_id is not null
              and (e.id is null
                   or (e.state = 'skipped' and e.updated_at < now() - interval '10 minutes')  -- fixed: the read's claim timer
                   or (e.state = 'failed' and e.updated_at < now() - v_failed))
            order by s.requested_at, s.id
            for update of s skip locked loop
    perform security.aer_read_supersession_close_v1(r.id, 'refused',
      case when r.e_id is null then 'the corrected read was not made: its read no longer exists'
           when r.e_state = 'skipped' then 'the corrected read was not made: ' || coalesce(nullif(btrim(r.reason), ''), 'skipped by the reader')
           -- the Layer 4 note comes first: the outcome is kept to 500 characters and aer.e13_not_read_pattern must still find it
           else 'the corrected read failed after ' || coalesce(r.attempts, 0) || ' tries'
                || case when coalesce(r.old_status, 'pending') <> 'pending'
                        then '; the Layer 4 item is no longer pending (' || r.old_status || coalesce(', ' || left(r.settled_by, 80), '') || ')' else '' end
                || ': ' || left(coalesce(nullif(btrim(r.reason), ''), 'no reason recorded'), 300) end,
      null, null);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;

-- 4. the outcome register accepts AER title identity
do $$
declare d text := pg_get_functiondef('security.aer_course_outcomes_build_v1(text)'::regprocedure);
begin
  execute pg_temp.s1536_edit(d, array[
$o1$  with scope as (select el.course_id from security.course_entry_eligible_v1() el),  -- CF-247 D6 (3 Nov 2026): the entry-reading eligibility rules$o1$,
$o2$(g.status = 'bound' and security.coverage_identity_allowed(c.provider_id, g.identity_basis, 'entry_requirements')) id_ok,$o2$
  ], array[
$n1$  with scope as (select el.course_id from security.course_entry_eligible_v1() el),  -- CF-247 D6 (3 Nov 2026): the entry-reading eligibility rules
  tid as materialized (select t.course_id from security.aer_title_identity_courses_v1() t),  -- s1536: AER title identity (alias D-A1, live) is an accepted identity$n1$,
$n2$(g.status = 'bound' and (security.coverage_identity_allowed(c.provider_id, g.identity_basis, 'entry_requirements') or c.id in (select tid.course_id from tid))) id_ok,$n2$
  ]);
end $$;

-- 5. no-source route: a page that passes AER title identity is matched; no Platform Admin decision is asked for
do $$
declare d text := pg_get_functiondef('security.aer_no_source_route_v1()'::regprocedure);
begin
  execute pg_temp.s1536_edit(d, array[
$o1$  bnd as (select c.provider_id, g.identity_basis, count(*) n$o1$,
$o2$where c.lifecycle_status = 'active' and c.provider_id in (select np.provider_id from np) group by 1, 2),$o2$,
$o3$coalesce(sum(b.n) filter (where not security.coverage_identity_allowed(b.provider_id, b.identity_basis, 'entry_requirements')), 0)::int n_unconfirmed$o3$,
$o4$when 'course_pages_unconfirmed' then x.unconfirmed || ' course pages are stored but matched to their course by title only, which is not admitted for entry requirements.'$o4$,
$o5$when 'course_pages_unconfirmed' then 'Platform Admin decision: admit title-matched pages for entry requirements, or a person confirms each course page.'$o5$
  ], array[
$n1$  bnd as (select c.provider_id, g.identity_basis, (c.id in (select t.course_id from security.aer_title_identity_courses_v1() t)) title_ok, count(*) n  -- s1536: AER title identity$n1$,
$n2$where c.lifecycle_status = 'active' and c.provider_id in (select np.provider_id from np) group by 1, 2, 3),$n2$,
$n3$coalesce(sum(b.n) filter (where not b.title_ok and not security.coverage_identity_allowed(b.provider_id, b.identity_basis, 'entry_requirements')), 0)::int n_unconfirmed$n3$,
$n4$when 'course_pages_unconfirmed' then x.unconfirmed || ' course pages are stored and matched to their course by title, but do not pass the AER title identity check (own verified site, not a shared host, a unique match and a provable study level), so they are not read for entry requirements.'$n4$,
$n5$when 'course_pages_unconfirmed' then 'No Platform Admin decision is needed: AER title identity (alias D-A1) is live and every course page that passes it is read. A person confirms each remaining course page.'$n5$
  ]);
end $$;

update pipeline.aer_gap_root_causes set next_action = 'Phase E discovery waves from stored copies, ordered by course count. Title-matched course pages are covered by AER title identity (alias D-A1, live).'
 where code = 'no_source' and next_action = 'Phase E discovery waves from stored copies, ordered by course count (needs D-A1).';
update pipeline.aer_gap_findings set next_action = 'Course pages are stored and matched by title. No Platform Admin decision is needed: AER title identity (alias D-A1) is live and every course page that passes it is read; a person confirms each remaining course page.'
 where root_cause = 'no_source' and state in ('open', 'reopened') and evidence->>'route' = 'course_pages_unconfirmed'
   and next_action = 'Phase E discovery waves from stored copies, ordered by course count (needs D-A1).';

-- 6. routing of the active_rows_exist reads that no replacement request names
create table if not exists pipeline.aer_replacement_routes (
  review_item_id uuid primary key references pipeline.layer4_review_items(id),
  course_id uuid not null references catalogue.courses(id),
  provider_id uuid references catalogue.providers(id),
  route text not null check (route in ('waiting_e13', 'held', 'linked', 'settled')),
  hold_code text,
  hold_reason text,
  next_action text,
  rule jsonb not null default '{}'::jsonb,
  first_routed_at timestamptz not null default now(),
  routed_at timestamptz not null default now(),
  settled_at timestamptz);
comment on table pipeline.aer_replacement_routes is 'CF-247 s1536 (AER gridlock v3 priority 1): every waiting course read whose latest machine decision is active_rows_exist and that no replacement request (D-R2) names, with its route: waiting for E13 recovery or held with the recovery rule''s reason. Linked and settled rows are kept as history.';
create index if not exists aer_replacement_routes_open_idx on pipeline.aer_replacement_routes (hold_code) where route in ('waiting_e13', 'held');

create or replace function security.aer_replacement_route_v1()
returns jsonb language plpgsql security definer set search_path = '' as $function$
-- s1536: routes each unlinked active_rows_exist read one by one; nothing is approved, requested or withdrawn here (E13 recovery raises requests)
declare v_every boolean := security.pipeline_num_v1('aer.e13_recover_every_provider', 0) >= 1;
        v_prov text[] := security.pipeline_list_v1('aer.e13_recover_providers', '[]'::jsonb);
        v_on boolean := security.pipeline_num_v1('aer.e13_recover_on', 0) >= 1;
        r record; v_rule jsonb; v_code text; v_why text; v_route text; v_n int := 0; v_linked int := 0; v_settled int := 0; v_by jsonb; v_e13 jsonb;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('cf247.aer.replacement_route', 0)) then return jsonb_build_object('state', 'busy'); end if;
  v_e13 := security.aer_e13_recover_v1(true);  -- what E13 recovery would do now (a preview writes nothing)
  update pipeline.aer_replacement_routes z set route = 'linked', routed_at = now()
   where z.route in ('waiting_e13', 'held')
     and exists (select 1 from pipeline.aer_read_supersessions s where s.old_item_id = z.review_item_id or s.new_item_id = z.review_item_id);
  get diagnostics v_linked = row_count;
  update pipeline.aer_replacement_routes z set route = 'settled', settled_at = now(), routed_at = now()
   where z.route in ('waiting_e13', 'held')
     and not exists (select 1 from pipeline.layer4_review_items i where i.id = z.review_item_id and i.status = 'pending');
  get diagnostics v_settled = row_count;
  for r in
    with pend as (select i.id, i.entity_id course_id from pipeline.layer4_review_items i where i.status = 'pending' and i.field_code = 'course_entry_first_read'),
    lm as (select distinct on (m.review_item_id) m.review_item_id, m.reason_code
             from pipeline.aer_machine_admissions m join pend p on p.id = m.review_item_id
            order by m.review_item_id, m.created_at desc, m.id desc)
    select p.id, p.course_id, co.provider_id
      from pend p join lm on lm.review_item_id = p.id and lm.reason_code = 'active_rows_exist'
      join catalogue.courses co on co.id = p.course_id
     where not exists (select 1 from pipeline.aer_read_supersessions s where s.old_item_id = p.id or s.new_item_id = p.id)
     order by p.id
  loop
    v_rule := security.aer_recovery_rule_v1(r.id);
    v_why := nullif(v_rule->>'why', '');
    if coalesce((v_rule->>'eligible')::boolean, false) then
      if not v_on then
        v_route := 'held'; v_code := 'e13_off'; v_why := 'eligible for a corrected read, but E13 recovery is switched off (aer.e13_recover_on)';
      elsif not (v_every or r.provider_id::text = any (v_prov)) then
        v_route := 'held'; v_code := 'outside_e13_scope';
        v_why := 'eligible for a corrected read, but its university is not in E13 recovery (aer.e13_recover_providers; aer.e13_recover_every_provider is 0)';
      elsif nullif(v_e13->>'refusal', '') is not null then
        v_route := 'held'; v_code := 'e13_refused'; v_why := 'eligible for a corrected read, but E13 recovery is refusing: ' || (v_e13->>'refusal');
      else
        v_route := 'waiting_e13'; v_code := 'e13_due';
        v_why := 'eligible for a corrected read: E13 recovery raises the replacement request within its daily (aer.e13_recover_daily_max) and pilot (aer.e13_recover_total_max) allowances';
      end if;
    else
      v_route := 'held';
      v_code := case when v_why ~* 'manual lock' then 'manual_lock'
                     when v_why ~* 'human input needed' then 'waits_for_person'
                     when v_why ~* 'no stored copy' then 'no_stored_copy'
                     when v_rule->>'class' = 'ready' then 'ready_for_review'
                     when v_rule->>'class' = 'decision' then 'person_decides_rows'
                     else 'rule_' || coalesce(v_rule->>'class', 'unknown') end;
      v_why := coalesce(v_why, nullif(v_rule->>'next_action', ''), 'not eligible for a corrected read');
    end if;
    insert into pipeline.aer_replacement_routes as z (review_item_id, course_id, provider_id, route, hold_code, hold_reason, next_action, rule)
    values (r.id, r.course_id, r.provider_id, v_route, v_code, left(v_why, 500), left(v_rule->>'next_action', 500), v_rule)
    on conflict (review_item_id) do update set route = excluded.route, hold_code = excluded.hold_code, hold_reason = excluded.hold_reason,
      next_action = excluded.next_action, rule = excluded.rule, routed_at = now(), settled_at = null;
    v_n := v_n + 1;
  end loop;
  select coalesce(jsonb_object_agg(x.k, x.n), '{}'::jsonb) into v_by
    from (select z.hold_code k, count(*) n from pipeline.aer_replacement_routes z where z.route in ('waiting_e13', 'held') group by 1) x;
  return jsonb_build_object('routed', v_n, 'linked', v_linked, 'settled', v_settled, 'open_by_code', v_by, 'at', now());
end $function$;

-- 7. individual revalidation of title-bound courses with active rows that fail both identity checks (no automatic withdrawal)
create table if not exists pipeline.aer_identity_revalidations (
  course_id uuid primary key references catalogue.courses(id),
  provider_id uuid not null references catalogue.providers(id),
  country text,
  url text,
  identity_basis text,
  active_rows int not null default 0,
  admitted_by text,
  title_check jsonb not null,
  sibling_check jsonb not null,
  state text not null check (state in ('needs_person', 'cleared')),
  decision text check (decision in ('confirmed', 'disputed')),
  decided_by uuid,
  decided_at timestamptz,
  decision_note text,
  first_checked_at timestamptz not null default now(),
  checked_at timestamptz not null default now());
comment on table pipeline.aer_identity_revalidations is 'CF-247 s1536 (AER gridlock v3 priority 4b): courses with active entry requirements bound to their page by a title basis that fail both AER title identity and AER sibling page identity, each checked on its own and listed for a person. Rows are never withdrawn automatically; cleared when a later check passes or the course no longer qualifies.';

create or replace function security.aer_identity_revalidate_v1()
returns jsonb language plpgsql security definer set search_path = '' as $function$
-- s1536: each course is checked on its own with the live checks (security.aer_title_identity_ok_v1, security.entry_sibling_identity_v1);
-- the entry requirements are never changed here
declare r record; v_t jsonb; v_s jsonb; v_need int := 0; v_checked int := 0; v_cleared int := 0;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('cf247.aer.identity_revalidation', 0)) then return jsonb_build_object('state', 'busy'); end if;
  for r in
    with act as (select q.course_id, count(*) n from catalogue.course_entry_requirements q where q.status = 'active' group by 1),
    b as (select distinct on (g.course_id) g.course_id, g.url, g.identity_basis
            from pipeline.coverage_course_pages g join act on act.course_id = g.course_id
           where g.status = 'bound' and coalesce(security.toolset_setting('pipeline', 'aer.title_identity_bases'), '[]'::jsonb) ? coalesce(g.identity_basis, '')
           order by g.course_id, g.bound_at desc nulls last),
    t as materialized (select x.course_id from security.aer_title_identity_courses_v1() x)
    select b.course_id, b.url, b.identity_basis, act.n, c.provider_id, k.iso_alpha2 cc
      from b join act on act.course_id = b.course_id join catalogue.courses c on c.id = b.course_id
      join catalogue.providers p on p.id = c.provider_id left join ref.countries k on k.id = p.country_id
     where not exists (select 1 from t where t.course_id = b.course_id)
     order by b.course_id
  loop
    v_checked := v_checked + 1;
    v_t := security.aer_title_identity_ok_v1(r.course_id);
    continue when coalesce((v_t->>'ok')::boolean, false);
    v_s := security.entry_sibling_identity_v1(r.course_id, r.url);
    continue when coalesce((v_s->>'ok')::boolean, false);
    insert into pipeline.aer_identity_revalidations as z (course_id, provider_id, country, url, identity_basis, active_rows, admitted_by, title_check, sibling_check, state)
    values (r.course_id, r.provider_id, r.cc, r.url, r.identity_basis, r.n,
            coalesce((select m.rule || ' (' || m.outcome || ', ' || to_char(m.created_at at time zone 'Australia/Melbourne', 'DD Mon YYYY') || ')'
                        from pipeline.aer_machine_admissions m where m.course_id = r.course_id order by m.created_at desc, m.id desc limit 1),
                     'no machine admission record (an older enrichment job)'),
            v_t, v_s, 'needs_person')
    on conflict (course_id) do update set provider_id = excluded.provider_id, country = excluded.country, url = excluded.url, identity_basis = excluded.identity_basis,
      active_rows = excluded.active_rows, admitted_by = excluded.admitted_by, title_check = excluded.title_check, sibling_check = excluded.sibling_check,
      state = 'needs_person', checked_at = now();
    v_need := v_need + 1;
  end loop;
  -- a listed course this run did not list again (it passes a check now, or no longer has active rows bound by a title basis) is cleared
  update pipeline.aer_identity_revalidations z set state = 'cleared', checked_at = now()
   where z.state = 'needs_person' and z.checked_at < now();  -- now() is this run's transaction time, the time every row listed above carries
  get diagnostics v_cleared = row_count;
  return jsonb_build_object('checked', v_checked, 'needs_person', v_need, 'cleared', v_cleared, 'at', now());
end $function$;

create or replace function public.admin_aer_identity_revalidation_decide_v1(p_course uuid, p_decision text, p_note text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
-- s1536: records a person's decision on one course; its entry requirements are not changed (a withdrawal stays a Layer 4 action)
declare v_n int;
begin
  if auth.uid() is null or security.current_role_rank() < 6 then raise exception 'Platform Admin role required' using errcode = '42501'; end if;
  if p_decision not in ('confirmed', 'disputed') then raise exception 'INVALID_INPUT: decision is confirmed or disputed' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_note, ''))) < 8 then raise exception 'INVALID_INPUT: a note of at least 8 characters is required' using errcode = '22023'; end if;  -- fixed: the platform's minimum reason length
  update pipeline.aer_identity_revalidations set decision = p_decision, decided_by = auth.uid(), decided_at = now(), decision_note = left(p_note, 1000)
   where course_id = p_course and state = 'needs_person';
  get diagnostics v_n = row_count;
  if v_n = 0 then raise exception 'INVALID_INPUT: the course is not waiting for a revalidation decision' using errcode = '22023'; end if;
  return jsonb_build_object('course_id', p_course, 'decision', p_decision, 'at', now());
end $function$;

-- 8. the AER report under the v3 reporting rules
create or replace function security.aer_gridlock_report_v1()
returns jsonb language sql stable security definer set search_path = '' as $function$
  with pend as (select i.id, i.entity_id, i.field_code from pipeline.layer4_review_items i
                 where i.status = 'pending' and i.field_code in ('course_entry_first_read', 'entry_matrix_first_run')),
  clm as (select distinct on (m.review_item_id) m.review_item_id, m.course_id, m.reason_code
            from pipeline.aer_machine_admissions m join pend p on p.id = m.review_item_id and p.field_code = 'course_entry_first_read'
           order by m.review_item_id, m.created_at desc, m.id desc),
  mlm as (select distinct on (m.review_item_id) m.review_item_id, coalesce(m.reason_code, m.outcome) code
            from pipeline.aer_matrix_machine_admissions m join pend p on p.id = m.review_item_id and p.field_code = 'entry_matrix_first_run'
           order by m.review_item_id, m.created_at desc, m.id desc),
  ar as (select c.review_item_id, c.course_id,
                exists (select 1 from pipeline.aer_read_supersessions s where s.old_item_id = c.review_item_id and s.state = 'refused') refused,
                exists (select 1 from pipeline.aer_read_supersessions s where s.new_item_id = c.review_item_id) completed_new,
                exists (select 1 from pipeline.aer_read_supersessions s where s.old_item_id = c.review_item_id and s.state = 'requested') requested,
                (select string_agg(s.outcome, ' | ') from pipeline.aer_read_supersessions s where s.old_item_id = c.review_item_id and s.state = 'refused') why
           from clm c where c.reason_code = 'active_rows_exist'),
  e13 as (select r.ran_at, r.detail->'technical'->'e13_recover' d from pipeline.aer_schedule_runs r
           where r.detail->'technical' ? 'e13_recover' order by r.id desc limit 1),
  tid as materialized (select t.course_id from security.aer_title_identity_courses_v1() t)
  select jsonb_build_object(
    'snapshot_aedt', to_char(now() at time zone 'Australia/Melbourne', 'DD Mon YYYY HH24:MI') || ' AEDT',
    'rules', 'Pending items only; the latest machine row per review item (created_at desc, id desc); distinct course counts; course and matrix decisions kept apart; refusal reasons overlap and are never added together.',
    'queue', jsonb_build_object('course_reads', (select count(*) from pend where field_code = 'course_entry_first_read'),
                                'matrix_reads', (select count(*) from pend where field_code = 'entry_matrix_first_run')),
    'course_latest_machine', (select coalesce(jsonb_agg(jsonb_build_object('decision', x.k, 'items', x.n, 'courses', x.c) order by x.n desc), '[]'::jsonb)
                                from (select coalesce(c.reason_code, 'no machine decision') k, count(*) n, count(distinct c.course_id) c from clm c group by 1) x),
    'matrix_latest_machine', (select coalesce(jsonb_agg(jsonb_build_object('decision', x.k, 'items', x.n) order by x.n desc), '[]'::jsonb)
                                from (select coalesce(m.code, 'no machine decision') k, count(*) n
                                        from pend p left join mlm m on m.review_item_id = p.id where p.field_code = 'entry_matrix_first_run' group by 1) x),
    'active_rows_exist', jsonb_build_object(
       'items', (select count(*) from ar), 'courses', (select count(distinct course_id) from ar),
       'replacement_refused', (select count(*) from ar where refused),
       'replacement_completed_new_read', (select count(*) from ar where completed_new),
       'replacement_requested', (select count(*) from ar where requested and not refused and not completed_new),
       'unlinked', (select count(*) from ar where not refused and not completed_new and not requested),
       'unlinked_without_route', (select count(*) from ar where not refused and not completed_new and not requested
                                   and not exists (select 1 from pipeline.aer_replacement_routes z where z.review_item_id = ar.review_item_id and z.route in ('waiting_e13', 'held'))),
       'routes_by_code', (select coalesce(jsonb_object_agg(x.k, x.n), '{}'::jsonb) from (select z.hold_code k, count(*) n from pipeline.aer_replacement_routes z
                           join ar on ar.review_item_id = z.review_item_id where z.route in ('waiting_e13', 'held') group by 1) x),
       'refusal_reasons_overlapping', jsonb_build_object(
          'note', 'one refusal can cite several reasons: do not add these counts',
          'drops_printed_requirement', (select count(*) from ar where refused and why ~* 'printed requirement'),
          'domestic_rows_for_everyone', (select count(*) from ar where refused and why ~* 'domestic'),
          'e13_row_limit', (select count(*) from ar where refused and why ~* 'E13'),
          'no_proven_course_page', (select count(*) from ar where refused and why ~* 'no proven course page'),
          'rows_not_entry_requirements', (select count(*) from ar where refused and why ~* 'not entry requirements'),
          'page_proof_does_not_admit', (select count(*) from ar where refused and why ~* 'proof does not admit'),
          'states_no_requirement', (select count(*) from ar where refused and why ~* 'states no requirement'))),
    'replacement_requests', jsonb_build_object(
       'requested', (select count(*) from pipeline.aer_read_supersessions s where s.state = 'requested'),
       'requested_older_than_alert', (select count(*) from pipeline.aer_read_supersessions s where s.state = 'requested'
                                        and s.requested_at < now() - make_interval(hours => security.pipeline_num_v1('aer.replacement_request_alert_hours', 24)::int)),
       'superseded', (select count(*) from pipeline.aer_read_supersessions s where s.state = 'superseded'),
       'refused', (select count(*) from pipeline.aer_read_supersessions s where s.state = 'refused')),
    'e13_last_run', (select jsonb_build_object('ran_aedt', to_char(e13.ran_at at time zone 'Australia/Melbourne', 'DD Mon HH24:MI'),
                       'candidates', e13.d->'candidates', 'room', e13.d->'room', 'asked', e13.d->'asked', 'held', e13.d->'held', 'silent', e13.d->'silent') from e13),
    'title_identity', jsonb_build_object(
       'unresolved_passing_now', (select count(*) from pipeline.aer_course_outcomes o where o.outcome = 'identity_unresolved'
                                    and o.course_id in (select tid.course_id from tid)),
       'revalidation_needs_person', (select coalesce(jsonb_object_agg(x.cc, x.n), '{}'::jsonb) from (select coalesce(z.country, '?') cc, count(*) n
                                       from pipeline.aer_identity_revalidations z where z.state = 'needs_person' group by 1) x),
       'revalidation_decided', (select count(*) from pipeline.aer_identity_revalidations z where z.state = 'needs_person' and z.decision is not null)),
    'no_source_findings', (select coalesce(jsonb_object_agg(x.k, x.n), '{}'::jsonb) from (select coalesce(g.evidence->>'route', '?') k, count(*) n
                             from pipeline.aer_gap_findings g where g.root_cause = 'no_source' and g.state in ('open', 'reopened') group by 1) x))
$function$;

create or replace function public.admin_aer_gridlock_report_v1()
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
begin
  if auth.uid() is null or security.current_role_rank() < 4 then raise exception 'Pipeline Operator role required' using errcode = '42501'; end if;
  return security.aer_gridlock_report_v1();
end $function$;

-- 9. alerts on the existing queue watch
insert into pipeline.queue_watch (key, label, area, purpose, jobnames, tools, pending_sql, progress_sql, done_sql, failed_sql, exhausted_sql, exhausted_label, fix_at, sort, enabled, cap_sql)
values
  ('aer_replacement_requests', 'AER replacement requests (D-R2)', 'AER',
   'Corrected reads asked for held course reads. A request still open after aer.replacement_request_alert_hours means its read never settled.',
   '{aer-scheduled-read}', '{}',
   $q$select count(*) from pipeline.aer_read_supersessions s where s.state = 'requested' and s.requested_at < now() - make_interval(hours => security.pipeline_num_v1('aer.replacement_request_alert_hours', 24)::int)$q$,
   $q$select max(s.closed_at) from pipeline.aer_read_supersessions s where s.closed_at - s.requested_at > make_interval(hours => security.pipeline_num_v1('aer.replacement_request_alert_hours', 24)::int)$q$,
   $q$select count(*) from pipeline.aer_read_supersessions s where s.closed_at >= $1 and s.closed_at - s.requested_at > make_interval(hours => security.pipeline_num_v1('aer.replacement_request_alert_hours', 24)::int)$q$,
   $q$select count(*) from pipeline.aer_read_supersessions s where false and s.requested_at >= $1$q$,
   $q$select 0::bigint$q$, null, '#entry-requirements?tab=sources', 180, true, null),
  ('aer_e13_recovery', 'AER technical recovery (E13)', 'AER',
   'Reads held course reads again from their stored copy. Stuck when the latest run had candidates and room, asked nothing and recorded no reason.',
   '{aer-scheduled-read}', '{}',
   $q$select coalesce((select (d->>'candidates')::bigint from (select r.detail->'technical'->'e13_recover' d from pipeline.aer_schedule_runs r where r.detail->'technical' ? 'e13_recover' order by r.id desc limit 1) z where coalesce((d->>'room')::int, 0) > 0 and coalesce((d->>'asked')::int, 0) = 0), 0)$q$,
   $q$select max(r.ran_at) from pipeline.aer_schedule_runs r where coalesce((r.detail->'technical'->'e13_recover'->>'asked')::int, 0) > 0$q$,
   $q$select count(*) from pipeline.aer_schedule_runs r where r.ran_at >= $1 and coalesce((r.detail->'technical'->'e13_recover'->>'asked')::int, 0) > 0$q$,
   $q$select count(*) from pipeline.aer_schedule_runs r where false and r.ran_at >= $1$q$,
   $q$select 0::bigint$q$, null, '#entry-requirements?tab=sources', 181, true,
   $q$select 'Every E13 candidate is held: ' || string_agg(h.key || ' (' || h.value || ')', '; ' order by h.value::int desc) from (select r.detail->'technical'->'e13_recover' d from pipeline.aer_schedule_runs r where r.detail->'technical' ? 'e13_recover' order by r.id desc limit 1) z, jsonb_each_text(z.d->'held') h where not coalesce((z.d->>'silent')::boolean, false) and coalesce((z.d->>'asked')::int, 0) = 0$q$)
on conflict (key) do nothing;

-- 10. lanes on the existing coverage-lane dispatcher (no cron job)
insert into pipeline.field_execution_registry (lane_code, kind, legacy_job, call_sql, call_md5, schedule, priority, enabled, mode, budget_ms, expected_ms, uses_ai, owner, note)
values ('aer-replacement-routing', 'worker_lane', 'aer-replacement-routing', 'select security.aer_replacement_route_v1()', md5('select security.aer_replacement_route_v1()'),
        '25 * * * *', 60, true, 'live', 30000, 8000, false, 'S1-Build',
        'CF-247 s1536: routes each unlinked active_rows_exist course read (waiting for E13 or held with its reason); no pg_cron job'),
       ('aer-identity-revalidation', 'worker_lane', 'aer-identity-revalidation', 'select security.aer_identity_revalidate_v1()', md5('select security.aer_identity_revalidate_v1()'),
        '35 * * * *', 60, true, 'live', 30000, 8000, false, 'S1-Build',
        'CF-247 s1536: individual revalidation of title-bound courses with active rows that fail both identity checks (no withdrawal); no pg_cron job')
on conflict (lane_code) do nothing;

revoke execute on function security.aer_replacement_route_v1(), security.aer_identity_revalidate_v1(), security.aer_gridlock_report_v1() from public, anon, authenticated;
revoke execute on function public.admin_aer_gridlock_report_v1(), public.admin_aer_identity_revalidation_decide_v1(uuid, text, text) from public, anon;
grant execute on function public.admin_aer_gridlock_report_v1(), public.admin_aer_identity_revalidation_decide_v1(uuid, text, text) to authenticated;

-- 11. run once: settle (113 failed reads, one record at a time through the guard) and route. The revalidation list is built by its lane
--     (aer-identity-revalidation, the first hour after deploy), which keeps this migration inside the dry-run time limit.
do $$
declare v_settled int; v_route jsonb; v_left int; v_pu0 int; v_pu1 int; v_pend int;
begin
  v_pu0 := (security.aer_e13_recover_v1(true)->>'pilot_used')::int;
  v_settled := security.aer_supersession_settle_v1();
  -- a failed read whose Layer 4 item was already settled is not a read made: the E13 pilot total moves only by the ones still pending
  v_pu1 := (security.aer_e13_recover_v1(true)->>'pilot_used')::int;
  select count(*) into v_pend from pipeline.aer_read_supersessions s join pipeline.layer4_review_items i on i.id = s.old_item_id
   where s.closed_at = now() and s.reason like 'AER technical recovery (E13)%' and i.status = 'pending';
  if v_pu1 - v_pu0 > v_pend then raise exception 's1536: settling moved the E13 pilot total from % to % (only % still pending)', v_pu0, v_pu1, v_pend; end if;
  v_route := security.aer_replacement_route_v1();
  with pend as (select i.id from pipeline.layer4_review_items i where i.status = 'pending' and i.field_code = 'course_entry_first_read'),
  lm as (select distinct on (m.review_item_id) m.review_item_id, m.reason_code from pipeline.aer_machine_admissions m join pend p on p.id = m.review_item_id
          order by m.review_item_id, m.created_at desc, m.id desc)
  select count(*) into v_left from lm
   where lm.reason_code = 'active_rows_exist'
     and not exists (select 1 from pipeline.aer_read_supersessions s where s.old_item_id = lm.review_item_id or s.new_item_id = lm.review_item_id)
     and not exists (select 1 from pipeline.aer_replacement_routes z where z.review_item_id = lm.review_item_id and z.route in ('waiting_e13', 'held'));
  raise notice 's1536 settled % replacement request(s) (E13 pilot total % -> %); routes %; unlinked without a route %', v_settled, v_pu0, v_pu1, v_route, v_left;
  if v_left <> 0 then raise exception 's1536: % active_rows_exist read(s) are still unlinked without a route', v_left; end if;
end $$;

-- 12. post-checks
do $$
declare d text;
begin
  d := pg_get_functiondef('security.aer_e13_recover_v1(boolean)'::regprocedure);
  if position('aer.e13_recover_every_provider' in d) = 0 or position('''silent''' in d) = 0 then raise exception 's1536: E13 recovery edit missing'; end if;
  d := pg_get_functiondef('security.aer_course_outcomes_build_v1(text)'::regprocedure);
  if position('aer_title_identity_courses_v1' in d) = 0 then raise exception 's1536: outcome register edit missing'; end if;
  d := pg_get_functiondef('security.aer_no_source_route_v1()'::regprocedure);
  if position('Platform Admin decision: admit title-matched' in d) > 0 then raise exception 's1536: no-source wording edit missing'; end if;
  if exists (select 1 from pipeline.aer_read_supersessions s join pipeline.field_enrich_items e on e.id = s.enrich_item_id
              where s.state = 'requested' and e.state = 'failed' and e.updated_at < now() - make_interval(hours => security.pipeline_num_v1('aer.supersession_failed_settle_hours', 24)::int)) then
    raise exception 's1536: a failed corrected read older than the settle time is still requested';
  end if;
  if (select count(*) from pipeline.queue_watch where key in ('aer_replacement_requests', 'aer_e13_recovery')) <> 2 then raise exception 's1536: queue watch rows missing'; end if;
  raise notice 's1536 md5: e13 %, settle %, build %, route %', md5(pg_get_functiondef('security.aer_e13_recover_v1(boolean)'::regprocedure)),
    md5(pg_get_functiondef('security.aer_supersession_settle_v1()'::regprocedure)), md5(pg_get_functiondef('security.aer_course_outcomes_build_v1(text)'::regprocedure)),
    md5(pg_get_functiondef('security.aer_no_source_route_v1()'::regprocedure));
end $$;
