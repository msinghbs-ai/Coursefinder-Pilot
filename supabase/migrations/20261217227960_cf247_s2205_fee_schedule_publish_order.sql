-- CF-247 s2205 FeeSchedule-PublishOrder (COORD-S1 release 266 §2; name approved by COORD-S1 under the Platform Admin's 26 Dec 2026 item 2 delegation,
-- release 266, 26 Dec 2026 23:28 AEDT; SS-Programme-Control PC-20261226-2316-R265). Generic engine; no university, source, address, course code,
-- amount or year in this file.
-- The loop: a new fee list's search gate opened only on an already-valid receipt (s2071 trigger fee_schedule_gate_on_validation), and a receipt is
-- valid only when the consumers show the fee, which they cannot while the gate is shut. The validator is split into two verdicts, without touching it:
--   (a) pre-publication proof: the validator's own outcome passed every check but consumer_showing (state cannot_validate, reason
--       consumer_not_showing, missing exactly {consumer_showing}), or is valid; and security.fee_schedule_prepublication_proof_v1 checks the WHOLE
--       active publishable cohort of the source: every provider_current_tuition row of the source that is active or held (a status outside
--       validator_lists.retired_row_statuses) has its latest pilot_write_v1 receipt, method schedule_verified, naming this source; the row was not
--       written before its first receipt; nothing changed it after that receipt; it equals the receipt's after-values; the receipt's registration is
--       active, of the row's year, with the registered basis (security.fee_schedule_expected_basis_v1) and, when the registration lists codes, one of
--       the course's own registration codes; audience international; no manual lock on the fields the validator's target names; and the receipt's
--       latest outcome is (a) or valid, not superseded. One failing row keeps the gate shut, and the answer names each failing row and its reason.
--   (b) final verdict: the validator itself, unchanged: consumer_not_showing stays cannot_validate until both consumers show the fee.
--   * Only (a) opens a gate, and only where the source has NO gate row: a blocked or not-approved gate is never touched. Opening goes through the
--     existing helper security.fee_schedule_search_gate_open_v1 (s2071; qualification check, never over a blocked row, winning row re-read), which
--     queues the cohort's courses for the refresh; the next validator run gives (b).
--   * Under an approved gate, a course whose receipt is still (a) is queued for the refresh once after the gate opened, never again (no loop). A
--     valid outcome under an approved gate queues its course as before (s2071).
--   * Each opening, and each held answer whose blocking rows differ from the last one recorded for the source, is one admin_control_events row
--     (area fees, action fee_schedule_prepublication_proof). With p_open false the proof only answers and writes nothing.
-- Rows written after a gate is open are judged by the writer's own checks and by the validator, as for every open source; this change does not add a
-- per-row filter to the search projection.
-- G3 untouched (no consumer object). Nothing dropped or deleted. No table, job or setting. No temporary objects. Spend: none.
-- The validator's own functions (and so security.pilot_write_validator_md5_v1) are not touched.
-- Replaces: security.fee_schedule_gate_on_validation_tg_v1 body (s2071; same signature): the gate opens from the pre-publication proof of the whole source cohort, not from one valid receipt
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2205-fee-schedule-publish-order-contract.spec.mjs; rolled-back database test supabase/tests/s2205_fee_schedule_publish_order.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.fee_schedule_gate_on_validation_tg_v1()'::regprocedure)) <> '0955dd57bded8faa808e438648ab7b3b' then
    raise exception 's2205: fee_schedule_gate_on_validation_tg_v1 is not the expected live body (s2071)'; end if;
  if md5(pg_get_functiondef('security.fee_schedule_search_gate_open_v1(uuid,uuid[],text)'::regprocedure)) <> 'a7cc02ffaf65781091a46f63fea45340' then
    raise exception 's2205: fee_schedule_search_gate_open_v1 is not the expected live body (s2071)'; end if;
end $pre$;

-- the basis a fee list's rows carry as registered: an annual-family period keeps the registration's own basis; any other period is its own basis
create or replace function security.fee_schedule_expected_basis_v1(p_reg pipeline.fee_schedule_registrations)
returns text
language sql
stable
set search_path to ''
as $function$
  select case when security.fee_basis_family_v1(coalesce(security.fee_schedule_period_v1(p_reg), 'year')) = 'annual' then p_reg.basis
              else security.fee_basis_family_v1(security.fee_schedule_period_v1(p_reg)) end
$function$;
comment on function security.fee_schedule_expected_basis_v1(pipeline.fee_schedule_registrations) is
  'CF-247 s2205: the basis a registered fee list''s rows carry: the registration''s basis for an annual-family period, otherwise the period''s own basis. Used by the pre-publication proof.';
revoke all on function security.fee_schedule_expected_basis_v1(pipeline.fee_schedule_registrations) from public, anon, authenticated;

create or replace function security.fee_schedule_prepublication_proof_v1(p_source uuid, p_courses uuid[] default null, p_ref text default null,
                                                                         p_open boolean default true)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_gate text; v_lock_entity text; v_lock_fields text[]; v_retired text[]; v_n int; v_rows jsonb; v_block jsonb; v_courses uuid[];
        v_digest text; v_last text; v_open jsonb; v_event bigint; v_outcome text;
begin
  if p_source is null then raise exception 'INVALID_INPUT: name the fee list source'; end if;
  if not exists (select 1 from pipeline.sources s where s.id = p_source and s.source_type = 'provider_fee_schedule' and s.status = 'active'
                   and exists (select 1 from pipeline.course_fact_source_qualifications q where q.source_id = s.id
                                 and q.qualification_status = 'qualified' and 'international_fee' = any (q.admitted_domains))) then
    return jsonb_build_object('verdict', 'pre_publication', 'source', p_source, 'outcome', 'not_qualified', 'opened', false);
  end if;
  select g.gate_status into v_gate from search.enrichment_source_gates g
   where g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition' and g.source_id = p_source;
  if v_gate is not null then  -- only a source with no gate row is opened; a blocked or not-approved gate is never touched
    return jsonb_build_object('verdict', 'pre_publication', 'source', p_source, 'outcome', 'gate_' || v_gate, 'opened', false);
  end if;
  select t.lock_entity, t.lock_fields into v_lock_entity, v_lock_fields from pipeline.pilot_write_validator_targets t where t.table_name = 'catalogue.course_fees';
  select coalesce(array_agg(x), '{}'::text[]) into v_retired
    from jsonb_array_elements_text(coalesce((select s.value from pipeline.platform_toolset_settings s
                                              where s.toolset_key = 'pipeline' and s.key = 'validator_lists.retired_row_statuses'), '[]'::jsonb)) x;

  select count(*),
         coalesce(jsonb_agg(jsonb_build_object('fee_id', z.id, 'course_id', z.course_id, 'receipt', z.rid, 'outcome', z.oid, 'passed', z.why is null) order by z.id), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_object('fee_id', z.id, 'course_id', z.course_id, 'receipt', z.rid, 'reason', z.why) order by z.id) filter (where z.why is not null), '[]'::jsonb),
         array_agg(distinct z.course_id)
    into v_n, v_rows, v_block, v_courses
    from (
      select f.id, f.course_id, rc.id rid, lo.id oid,
             case
               when f.status <> 'active' then 'held_row_' || f.status
               when rc.id is null then 'no_receipt'
               when coalesce(rc.detail->>'method', '') <> 'schedule_verified' or rc.detail->>'source_id' is distinct from p_source::text then 'receipt_not_this_list'
               when f.created_at < fr.first_at then 'written_before_receipt'
               when f.updated_at > rc.created_at then 'changed_after_receipt'
               when jsonb_typeof(rc.detail->'after') is distinct from 'object'
                 or (rc.detail->'after'->>'amount')::numeric is distinct from f.amount
                 or (rc.detail->'after'->>'fee_year')::int is distinct from f.fee_year
                 or rc.detail->'after'->>'basis' is distinct from f.basis
                 or rc.detail->'after'->>'audience' is distinct from f.audience
                 or rc.detail->'after'->>'currency_code' is distinct from f.currency_code
                 or rc.detail->'after'->>'course_id' is distinct from f.course_id::text
                 or rc.detail->'after'->>'source_id' is distinct from f.source_id::text
                 or rc.detail->'after'->>'evidence_id' is distinct from f.evidence_id::text then 'differs_from_receipt'
               when reg.n is null then 'registration_missing'
               when reg.n > 1 then 'registration_ambiguous'
               when reg.state is distinct from 'active' then 'registration_' || coalesce(reg.state, 'unknown')
               when f.fee_year is distinct from reg.fee_year then 'year_not_registered'
               when f.audience is distinct from 'international' then 'audience_not_international'
               when f.basis is distinct from reg.expected_basis then 'basis_not_as_registered'
               when coalesce(cardinality(reg.codes), 0) > 0
                    and not exists (select 1 from catalogue.course_registrations cr where cr.course_id = f.course_id
                                       and upper(btrim(cr.registration_code)) = any (select upper(btrim(k)) from unnest(reg.codes) k)) then 'code_not_registered'
               when v_lock_entity = 'course' and exists (select 1 from pipeline.manual_locks l where l.entity = v_lock_entity and l.entity_id = f.course_id
                                                           and l.field = any (coalesce(v_lock_fields, '{}'::text[]))) then 'manually_locked'
               when lo.id is null then 'not_validated'
               when lo.superseded_by_event_id is not null then 'superseded'
               when lo.state = 'valid' then null
               when lo.state = 'cannot_validate' and lo.reason = 'consumer_not_showing' and lo.missing = array['consumer_showing']::text[] then null
               else 'held_' || lo.state || coalesce(':' || lo.reason, '')
             end why
        from catalogue.course_fees f
        left join lateral (select e.id, e.created_at, e.detail from pipeline.admin_control_events e
                            where e.action = 'pilot_write_v1' and e.area = 'fees' and e.detail->>'row_id' = f.id::text
                            order by e.id desc limit 1) rc on true
        left join lateral (select min(e.created_at) first_at from pipeline.admin_control_events e
                            where e.action = 'pilot_write_v1' and e.area = 'fees' and e.detail->>'row_id' = f.id::text) fr on true
        left join lateral (select o.id, o.state, o.reason, o.missing, o.superseded_by_event_id from pipeline.pilot_write_outcomes o
                            where o.receipt_event_id = rc.id order by o.id desc limit 1) lo on true
        left join lateral (select r.state, r.fee_year, r.codes, security.fee_schedule_expected_basis_v1(r) expected_basis, count(*) over () n
                             from pipeline.fee_schedule_registrations r
                            where r.schedule_key = rc.detail->>'schedule'
                            order by (r.fee_year = f.fee_year) desc, r.updated_at desc limit 1) reg on true
       where f.source_id = p_source and f.fee_type = 'provider_current_tuition'
         and (f.status = 'active' or not (f.status = any (v_retired)))
    ) z;

  if coalesce(v_n, 0) = 0 then
    return jsonb_build_object('verdict', 'pre_publication', 'source', p_source, 'outcome', 'no_rows', 'opened', false, 'rows', 0);
  end if;
  v_outcome := case when jsonb_array_length(v_block) > 0 then 'held' else 'passed' end;
  if not coalesce(p_open, false) then  -- check only: nothing written
    return jsonb_build_object('verdict', 'pre_publication', 'source', p_source, 'outcome', v_outcome, 'opened', false, 'check_only', true,
                              'rows', v_n, 'blocking', v_block, 'cohort', v_rows);
  end if;

  if v_outcome = 'held' then
    v_digest := md5(v_block::text);
    select e.detail->>'blocking_md5' into v_last from pipeline.admin_control_events e
     where e.area = 'fees' and e.action = 'fee_schedule_prepublication_proof' and e.target = p_source::text order by e.id desc limit 1;
    if v_last is distinct from v_digest then
      insert into pipeline.admin_control_events (area, action, target, detail)
      values ('fees', 'fee_schedule_prepublication_proof', p_source::text,
              jsonb_build_object('verdict', 'pre_publication', 'outcome', 'held', 'source_id', p_source, 'rows', v_n, 'blocking', v_block,
                                 'blocking_md5', v_digest, 'ref', left(coalesce(p_ref, ''), 200), 'by', 'CF-247 s2205 FeeSchedule-PublishOrder'))
      returning id into v_event;
    end if;
    return jsonb_build_object('verdict', 'pre_publication', 'source', p_source, 'outcome', 'held', 'opened', false, 'rows', v_n,
                              'blocking', v_block, 'recorded', v_event);
  end if;

  v_open := security.fee_schedule_search_gate_open_v1(p_source, v_courses,
              'FeeSchedule-PublishOrder s2205 pre-publication proof of ' || v_n || ' rows; ' || left(coalesce(p_ref, ''), 80));
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('fees', 'fee_schedule_prepublication_proof', p_source::text,
          jsonb_build_object('verdict', 'pre_publication', 'outcome', v_open->>'outcome', 'source_id', p_source, 'rows', v_n, 'cohort', v_rows,
                             'blocking', '[]'::jsonb, 'blocking_md5', null, 'queued', v_open->'queued', 'given_courses', to_jsonb(p_courses),
                             'ref', left(coalesce(p_ref, ''), 200), 'by', 'CF-247 s2205 FeeSchedule-PublishOrder',
                             'final_verdict', 'the validator''s next run (consumer_showing on both consumers)'))
  returning id into v_event;
  return jsonb_build_object('verdict', 'pre_publication', 'source', p_source, 'outcome', v_open->>'outcome',
                            'opened', v_open->>'outcome' = 'opened', 'rows', v_n, 'queued', v_open->'queued', 'recorded', v_event);
end $function$;
comment on function security.fee_schedule_prepublication_proof_v1(uuid, uuid[], text, boolean) is
  'CF-247 s2205 FeeSchedule-PublishOrder: verdict (a), the pre-publication proof of a fee list source''s whole active and held provider_current_tuition cohort (receipt, written-by-receipt, unchanged since, equal to the receipt, registration active with year, basis and codes, audience, manual locks, the receipt''s latest validator outcome valid or missing only consumer_showing). Opens the search gate through security.fee_schedule_search_gate_open_v1 only when the source has no gate row and every row passes; names each failing row otherwise. p_open false: answer only.';
revoke all on function security.fee_schedule_prepublication_proof_v1(uuid, uuid[], text, boolean) from public, anon, authenticated;
grant execute on function security.fee_schedule_prepublication_proof_v1(uuid, uuid[], text, boolean) to service_role;

create or replace function security.fee_schedule_gate_on_validation_tg_v1()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare s record; v_gate text; v_at timestamptz; v_due uuid[];
begin
  for s in select (e.detail->>'source_id')::uuid source_id, array_agg(distinct (e.detail->>'course_id')::uuid) courses,
                  array_agg(distinct (e.detail->>'course_id')::uuid) filter (where o.state = 'valid') valid_courses, min(e.detail->>'schedule') schedule
             from new_rows o join pipeline.admin_control_events e on e.id = o.receipt_event_id
            where (o.state = 'valid' or (o.state = 'cannot_validate' and o.reason = 'consumer_not_showing' and o.missing = array['consumer_showing']::text[]))
              and e.area = 'fees' and e.action = 'pilot_write_v1' and e.detail->>'method' = 'schedule_verified'
              and e.detail->>'source_id' is not null and e.detail->>'course_id' is not null
            group by 1 loop
    begin
      select g.gate_status, g.approved_at into v_gate, v_at from search.enrichment_source_gates g
       where g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition' and g.source_id = s.source_id;
      if v_gate is null then
        -- s2205 (a): no gate row: the pre-publication proof of the whole source cohort decides; it opens only when every row passes
        perform security.fee_schedule_prepublication_proof_v1(s.source_id, s.courses, coalesce(s.schedule, 'schedule') || ' validator outcome', true);
      elsif v_gate = 'approved' then
        if s.valid_courses is not null then
          perform security.fee_schedule_search_gate_open_v1(s.source_id, s.valid_courses, coalesce(s.schedule, 'schedule') || ' validated');  -- as s2071
        end if;
        -- s2205 (b) waits on the refresh: a course still missing only consumer_showing is queued once after the gate opened, never again
        select array_agg(c) into v_due from unnest(s.courses) c
         where not (c = any (coalesce(s.valid_courses, '{}'::uuid[])))
           and not exists (select 1 from search.course_refresh_requests q where q.course_id = c and q.requested_at >= coalesce(v_at, '-infinity'::timestamptz));
        if v_due is not null then
          perform search.course_refresh_request_v1(v_due, 'fee schedule ' || left(coalesce(s.schedule, ''), 60) || ' final verdict');
        end if;
      end if;  -- a blocked or not-approved gate: nothing
    exception when others then null;  -- fixed: the gate step never stops the validator's insert; the next outcome tries again
    end;
  end loop;
  return null;
end $function$;
comment on function security.fee_schedule_gate_on_validation_tg_v1() is
  'CF-247 s2071, s2205: after a validation outcome of a verified fee-schedule receipt that is valid or missing only consumer_showing: with no gate row, the pre-publication proof of the whole source cohort (security.fee_schedule_prepublication_proof_v1) may open the gate; under an approved gate a valid course is queued as before and a course still not showing is queued once after the gate opened; a blocked gate is never touched.';

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.fee_schedule_prepublication_proof_v1', 'L3 publish', 'Fees',
   'Pre-publication proof (verdict a) of a fee list source cohort; opens its search gate only with no gate row and every row passing (s2205)', 'active', '{}'::text[], 's2205',
   'FeeSchedule-PublishOrder, COORD-S1 release 266 §2'),
  ('function', 'security.fee_schedule_expected_basis_v1', 'L3 publish', 'Fees', 'The basis a registered fee list''s rows carry (s2205)', 'active', '{}'::text[], 's2205',
   'FeeSchedule-PublishOrder, COORD-S1 release 266 §2')
on conflict do nothing;

-- read-back
do $rb$
begin
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception 's2205 read-back: the validator md5 changed'; end if;
  if not exists (select 1 from pg_trigger where tgname = 'fee_schedule_gate_on_validation' and tgrelid = 'pipeline.pilot_write_outcomes'::regclass and tgenabled <> 'D') then
    raise exception 's2205 read-back: no validation trigger'; end if;
  if pg_get_functiondef('security.fee_schedule_gate_on_validation_tg_v1()'::regprocedure) !~ 'fee_schedule_prepublication_proof_v1\(' then
    raise exception 's2205 read-back: the trigger does not call the pre-publication proof'; end if;
  if md5(pg_get_functiondef('security.fee_schedule_search_gate_open_v1(uuid,uuid[],text)'::regprocedure)) <> 'a7cc02ffaf65781091a46f63fea45340' then
    raise exception 's2205 read-back: the gate helper changed'; end if;
end $rb$;
