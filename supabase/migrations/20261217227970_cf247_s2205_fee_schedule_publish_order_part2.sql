-- CF-247 s2205 FeeSchedule-PublishOrder part 2 (COORD-S1 release 267 sections 1 and 2, release 268, release 270 section 3; same approved name, a fix
-- inside the item; name approved by COORD-S1 under the Platform Admin's 26 Dec 2026 item 2 delegation). Generic engine; no university, source,
-- address, course code, amount or year in this file.
-- Two changes to verdict (a), security.fee_schedule_prepublication_proof_v1 (s2205 first form, merged as #2593):
--   1. The registered basis is compared BY FAMILY (security.fee_basis_family_v1): annual and indicative_annual are one family, as release 265
--      section 2 says for every comparison. Whether students see the right label is met by order, not by this test: this part merges only after
--      the release 261 + 265 change has corrected the stored labels (release 268 section 2).
--   2. Each row is judged by its LATEST receipt (any fees receipt naming the row): a row withdrawn and written again counts as written (the first
--      form's written_before_receipt test, which compared the row with its FIRST receipt, is removed); a row whose latest receipt is a withdrawal
--      or reversal (after-status not active) is named latest_receipt_withdrawal and keeps the gate shut, and such a row stays in the cohort when this
--      list wrote it, even when its status is retired; a latest receipt from another write route is receipt_not_this_list.
--   3. The validation trigger (security.fee_schedule_gate_on_validation_tg_v1) records a failing gate step as one admin_control_events row (area fees,
--      action fee_schedule_prepublication_proof, outcome error, with the error), instead of swallowing it (release 271 section 7, S1-Acceptance 01:22);
--      it still never stops the validator's insert.
-- Every other check, the gate rule (only a source with no gate row), the s2071 helper and the validator are unchanged.
-- G3 untouched (no consumer object). Nothing dropped or deleted. No table, job or setting. No temporary objects. Spend: none.
-- Replaces: security.fee_schedule_prepublication_proof_v1 body (s2205 first form; same signature): basis compared by family; each row judged by its latest receipt; security.fee_schedule_gate_on_validation_tg_v1 body (s2205 first form): a failing gate step is recorded
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2205-fee-schedule-publish-order-contract.spec.mjs; rolled-back database test supabase/tests/s2205_fee_schedule_publish_order.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definition

do $pre$
begin
  if md5(pg_get_functiondef('security.fee_schedule_prepublication_proof_v1(uuid,uuid[],text,boolean)'::regprocedure)) <> 'b7bb32062ac927cf3ac5e25cdaebe29e' then
    raise exception 's2205 part 2: fee_schedule_prepublication_proof_v1 is not the expected live body (s2205 first form)'; end if;
  if md5(pg_get_functiondef('security.fee_schedule_gate_on_validation_tg_v1()'::regprocedure)) <> '82d47c9db1db5e7940526900591a5434' then
    raise exception 's2205 part 2: fee_schedule_gate_on_validation_tg_v1 is not the expected live body (s2205 first form)'; end if;
end $pre$;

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

  -- part 2: fees receipts of other contracts (a withdrawal and the like), read once through the area index; pilot_write_v1 receipts through their row index
  with w as materialized (
    select distinct on (e.detail->>'row_id') e.detail->>'row_id' row_id, e.id, e.action, e.detail->'after'->>'status' after_status
      from pipeline.admin_control_events e
     where e.area = 'fees' and e.detail ? 'row_id'
       and not (coalesce(e.detail->>'contract', '') = 'pilot_write_v1' or e.action = 'pilot_write_v1')
     order by e.detail->>'row_id', e.id desc)
  select count(*),
         coalesce(jsonb_agg(jsonb_build_object('fee_id', z.id, 'course_id', z.course_id, 'receipt', z.rid, 'outcome', z.oid, 'passed', z.why is null) order by z.id), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_object('fee_id', z.id, 'course_id', z.course_id, 'receipt', z.rid, 'reason', z.why) order by z.id) filter (where z.why is not null), '[]'::jsonb),
         array_agg(distinct z.course_id)
    into v_n, v_rows, v_block, v_courses
    from (
      select f.id, f.course_id, rc.id rid, lo.id oid,
             case
               -- part 2: each row is judged by its latest receipt (release 267 section 2): a withdrawal or reversal after the list's write is named
               when la.id is not null and la.action <> 'pilot_write_v1' and coalesce(la.after_status, '') <> 'active' then 'latest_receipt_withdrawal'
               when la.id is not null and la.action <> 'pilot_write_v1' then 'receipt_not_this_list'
               when f.status <> 'active' then 'held_row_' || f.status
               when rc.id is null then 'no_receipt'
               when coalesce(rc.detail->>'method', '') <> 'schedule_verified' or rc.detail->>'source_id' is distinct from p_source::text then 'receipt_not_this_list'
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
               when security.fee_basis_family_v1(f.basis) is distinct from security.fee_basis_family_v1(reg.expected_basis) then 'basis_not_as_registered'  -- part 2: by family (release 267 section 1)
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
        left join lateral (select x.id, x.action, x.after_status from (
                             (select e.id, e.action, e.detail->'after'->>'status' after_status from pipeline.admin_control_events e
                               where (e.detail->>'contract' = 'pilot_write_v1' or e.action = 'pilot_write_v1') and e.area = 'fees' and e.detail->>'row_id' = f.id::text
                               order by e.id desc limit 1)
                             union all
                             select w.id, w.action, w.after_status from w where w.row_id = f.id::text) x
                            order by x.id desc limit 1) la on true
        left join lateral (select o.id, o.state, o.reason, o.missing, o.superseded_by_event_id from pipeline.pilot_write_outcomes o
                            where o.receipt_event_id = rc.id order by o.id desc limit 1) lo on true
        left join lateral (select r.state, r.fee_year, r.codes, security.fee_schedule_expected_basis_v1(r) expected_basis, count(*) over () n
                             from pipeline.fee_schedule_registrations r
                            where r.schedule_key = rc.detail->>'schedule'
                            order by (r.fee_year = f.fee_year) desc, r.updated_at desc limit 1) reg on true
       where f.source_id = p_source and f.fee_type = 'provider_current_tuition'
         and (f.status = 'active' or not (f.status = any (v_retired))
              -- part 2: a row this list wrote whose latest receipt is a withdrawal or reversal stays in the cohort, named
              or (la.action <> 'pilot_write_v1' and coalesce(la.after_status, '') <> 'active'
                  and rc.detail->>'method' = 'schedule_verified' and rc.detail->>'source_id' = p_source::text))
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
  'CF-247 s2205 FeeSchedule-PublishOrder (part 2): verdict (a), the pre-publication proof of a fee list source''s whole active and held provider_current_tuition cohort, each row judged by its latest receipt (a row this list wrote whose latest receipt is a withdrawal or reversal is named; withdrawn and written again counts as written), unchanged since, equal to the receipt, registration active with year, basis by family and codes, audience, manual locks, the receipt''s latest validator outcome valid or missing only consumer_showing). Opens the search gate through security.fee_schedule_search_gate_open_v1 only when the source has no gate row and every row passes; names each failing row otherwise. p_open false: answer only.';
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
    exception when others then  -- fixed: the gate step never stops the validator's insert; the next outcome tries again
      -- part 2 (release 271 section 7): a failing proof is recorded as one event with its error, so it is never mistaken for no proof
      begin
        insert into pipeline.admin_control_events (area, action, target, detail)
        values ('fees', 'fee_schedule_prepublication_proof', s.source_id::text,
                jsonb_build_object('verdict', 'pre_publication', 'outcome', 'error', 'source_id', s.source_id, 'error', left(sqlerrm, 300), 'sqlstate', sqlstate,
                                   'ref', left(coalesce(s.schedule, ''), 200), 'by', 'CF-247 s2205 FeeSchedule-PublishOrder (trigger)'));
      exception when others then null;  -- fixed: recording the error never stops the validator's insert either
      end;
    end;
  end loop;
  return null;
end $function$;
comment on function security.fee_schedule_gate_on_validation_tg_v1() is
  'CF-247 s2071, s2205: after a validation outcome of a verified fee-schedule receipt that is valid or missing only consumer_showing: with no gate row, the pre-publication proof of the whole source cohort (security.fee_schedule_prepublication_proof_v1) may open the gate; under an approved gate a valid course is queued as before and a course still not showing is queued once after the gate opened; a blocked gate is never touched; a failing gate step is recorded as one event with its error (part 2).';


-- read-back
do $rb$
declare d text := pg_get_functiondef('security.fee_schedule_prepublication_proof_v1(uuid,uuid[],text,boolean)'::regprocedure);
begin
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception 's2205 part 2 read-back: the validator md5 changed'; end if;
  if position('''outcome'', ''error''' in pg_get_functiondef('security.fee_schedule_gate_on_validation_tg_v1()'::regprocedure)) = 0 then
    raise exception 's2205 part 2 read-back: the trigger does not record a failing gate step'; end if;
  if md5(pg_get_functiondef('security.fee_schedule_search_gate_open_v1(uuid,uuid[],text)'::regprocedure)) <> 'a7cc02ffaf65781091a46f63fea45340' then
    raise exception 's2205 part 2 read-back: the gate helper changed'; end if;
  if d ~ 'written_before_receipt' or d !~ 'latest_receipt_withdrawal' or d !~ 'security\.fee_basis_family_v1\(f\.basis\)' then
    raise exception 's2205 part 2 read-back: the proof is not the part 2 body'; end if;
end $rb$;
