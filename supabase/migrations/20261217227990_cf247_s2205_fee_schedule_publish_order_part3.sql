-- CF-247 s2205 FeeSchedule-PublishOrder part 3 (COORD-S1 release 278 sections 1 and 2, release 280 section 1; a fix inside the approved item, no new
-- name; name approved by COORD-S1 under the Platform Admin's 26 Dec 2026 item 2 delegation). Generic engine; no university, source, address, course
-- code, amount or year in this file.
--   1. A rightly withdrawn row leaves the cohort (release 278 section 1, S1-Acceptance on #2594): a row whose latest receipt is a withdrawal AND whose
--      status is not active is named withdrawn_not_shown in the proof's answer and event, and no longer counts, opens or blocks. The same row still
--      active keeps the gate shut (latest_receipt_withdrawal, as part 2). A restore makes the row's latest receipt a restore, so it is judged again.
--   2. One proof per source per validator run (release 278 section 1): the validator inserts one outcome per receipt, so the statement trigger ran a
--      proof after every receipt, part way through the run. Now the statement trigger (security.fee_schedule_gate_on_validation_tg_v1) only marks
--      each source (a transaction-local setting: the source's last qualifying outcome id and its courses), and a deferred constraint trigger
--      (fee_schedule_gate_after_run, security.fee_schedule_gate_after_run_tg_v1) runs the proof at the end of the run's transaction, once per marked
--      source with no gate row, on that source's last outcome. A validator firing (security.pilot_write_validator_tick_v1, up to its runs per tick)
--      is one transaction, so a firing writes at most one proof per source.
--   3. The proof reads that run's outcomes (release 280 section 1): at the end of the transaction every outcome of the run is in place, so a sibling
--      row that turns invalid in the same run keeps the gate shut.
-- Unchanged: every other check of the proof, the gate rule (only a source with no gate row; a blocked or not-approved gate never touched), the
-- approved-gate branch of the trigger (s2071 queueing and one refresh after opening), the s2071 helper and the validator (md5 1c92e4ad).
-- G3 untouched (no consumer object). Nothing dropped or deleted. No table, job or setting. No temporary objects. Spend: none.
-- Replaces: security.fee_schedule_prepublication_proof_v1 body (s2205 part 2; same signature): a withdrawn row that is not shown leaves the cohort, named; security.fee_schedule_gate_on_validation_tg_v1 body (s2205 part 2; same signature): marks the source, the proof moves to the end of the run
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2205-fee-schedule-publish-order-contract.spec.mjs; rolled-back database test supabase/tests/s2205_fee_schedule_publish_order.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.fee_schedule_prepublication_proof_v1(uuid,uuid[],text,boolean)'::regprocedure)) <> '993af7aa10500a0aa7b67a45e5792771' then
    raise exception 's2205 part 3: fee_schedule_prepublication_proof_v1 is not the expected live body (s2205 part 2)'; end if;
  if md5(pg_get_functiondef('security.fee_schedule_gate_on_validation_tg_v1()'::regprocedure)) <> '2beeea4e51880180d0dcbf50b27e1357' then
    raise exception 's2205 part 3: fee_schedule_gate_on_validation_tg_v1 is not the expected live body (s2205 part 2)'; end if;
  if md5(pg_get_functiondef('security.fee_schedule_search_gate_open_v1(uuid,uuid[],text)'::regprocedure)) <> 'a7cc02ffaf65781091a46f63fea45340' then
    raise exception 's2205 part 3: the gate helper is not the expected live body'; end if;
  if exists (select 1 from pg_trigger where tgname = 'fee_schedule_gate_after_run' and tgrelid = 'pipeline.pilot_write_outcomes'::regclass) then
    raise exception 's2205 part 3: trigger fee_schedule_gate_after_run already exists'; end if;
end $pre$;

create or replace function security.fee_schedule_prepublication_proof_v1(p_source uuid, p_courses uuid[] default null, p_ref text default null,
                                                                         p_open boolean default true)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_gate text; v_lock_entity text; v_lock_fields text[]; v_retired text[]; v_n int; v_rows jsonb; v_block jsonb; v_courses uuid[];
        v_digest text; v_last text; v_open jsonb; v_event bigint; v_outcome text; v_wd jsonb;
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
  -- part 3 (release 278 section 1): a row named withdrawn_not_shown has left the cohort: it is not counted, not opened and does not block; it is named
  select count(*) filter (where z.why is distinct from 'withdrawn_not_shown'),
         coalesce(jsonb_agg(jsonb_build_object('fee_id', z.id, 'course_id', z.course_id, 'receipt', z.rid, 'outcome', z.oid, 'passed', z.why is null) order by z.id)
                    filter (where z.why is distinct from 'withdrawn_not_shown'), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_object('fee_id', z.id, 'course_id', z.course_id, 'receipt', z.rid, 'reason', z.why) order by z.id)
                    filter (where z.why is not null and z.why <> 'withdrawn_not_shown'), '[]'::jsonb),
         array_agg(distinct z.course_id) filter (where z.why is distinct from 'withdrawn_not_shown'),
         coalesce(jsonb_agg(jsonb_build_object('fee_id', z.id, 'course_id', z.course_id, 'status', z.status, 'withdrawal', z.laid) order by z.id)
                    filter (where z.why = 'withdrawn_not_shown'), '[]'::jsonb)
    into v_n, v_rows, v_block, v_courses, v_wd
    from (
      select f.id, f.course_id, f.status, la.id laid, rc.id rid, lo.id oid,
             case
               -- part 2: each row is judged by its latest receipt (release 267 section 2): a withdrawal or reversal after the list's write is named
               -- part 3 (release 278 section 1): a rightly withdrawn row (latest receipt a withdrawal AND status not active) is not shown to students:
               -- it leaves the cohort, named; the same row still active keeps the gate shut; a restore makes its latest receipt a restore, so it is judged again
               when la.id is not null and la.action <> 'pilot_write_v1' and coalesce(la.after_status, '') <> 'active' and f.status <> 'active' then 'withdrawn_not_shown'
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
    return jsonb_build_object('verdict', 'pre_publication', 'source', p_source, 'outcome', 'no_rows', 'opened', false, 'rows', 0, 'withdrawn_not_shown', v_wd);
  end if;
  v_outcome := case when jsonb_array_length(v_block) > 0 then 'held' else 'passed' end;
  if not coalesce(p_open, false) then  -- check only: nothing written
    return jsonb_build_object('verdict', 'pre_publication', 'source', p_source, 'outcome', v_outcome, 'opened', false, 'check_only', true,
                              'rows', v_n, 'blocking', v_block, 'cohort', v_rows, 'withdrawn_not_shown', v_wd);
  end if;

  if v_outcome = 'held' then
    v_digest := md5(v_block::text);
    select e.detail->>'blocking_md5' into v_last from pipeline.admin_control_events e
     where e.area = 'fees' and e.action = 'fee_schedule_prepublication_proof' and e.target = p_source::text order by e.id desc limit 1;
    if v_last is distinct from v_digest then
      insert into pipeline.admin_control_events (area, action, target, detail)
      values ('fees', 'fee_schedule_prepublication_proof', p_source::text,
              jsonb_build_object('verdict', 'pre_publication', 'outcome', 'held', 'source_id', p_source, 'rows', v_n, 'blocking', v_block,
                                 'blocking_md5', v_digest, 'withdrawn_not_shown', v_wd, 'ref', left(coalesce(p_ref, ''), 200), 'by', 'CF-247 s2205 FeeSchedule-PublishOrder'))
      returning id into v_event;
    end if;
    return jsonb_build_object('verdict', 'pre_publication', 'source', p_source, 'outcome', 'held', 'opened', false, 'rows', v_n,
                              'blocking', v_block, 'withdrawn_not_shown', v_wd, 'recorded', v_event);
  end if;

  v_open := security.fee_schedule_search_gate_open_v1(p_source, v_courses,
              'FeeSchedule-PublishOrder s2205 pre-publication proof of ' || v_n || ' rows; ' || left(coalesce(p_ref, ''), 80));
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('fees', 'fee_schedule_prepublication_proof', p_source::text,
          jsonb_build_object('verdict', 'pre_publication', 'outcome', v_open->>'outcome', 'source_id', p_source, 'rows', v_n, 'cohort', v_rows,
                             'blocking', '[]'::jsonb, 'blocking_md5', null, 'withdrawn_not_shown', v_wd, 'queued', v_open->'queued', 'given_courses', to_jsonb(p_courses),
                             'ref', left(coalesce(p_ref, ''), 200), 'by', 'CF-247 s2205 FeeSchedule-PublishOrder',
                             'final_verdict', 'the validator''s next run (consumer_showing on both consumers)'))
  returning id into v_event;
  return jsonb_build_object('verdict', 'pre_publication', 'source', p_source, 'outcome', v_open->>'outcome',
                            'opened', v_open->>'outcome' = 'opened', 'rows', v_n, 'withdrawn_not_shown', v_wd, 'queued', v_open->'queued', 'recorded', v_event);
end $function$;
comment on function security.fee_schedule_prepublication_proof_v1(uuid, uuid[], text, boolean) is
  'CF-247 s2205 FeeSchedule-PublishOrder (part 3): verdict (a), the pre-publication proof of a fee list source''s whole active and held provider_current_tuition cohort, each row judged by its latest receipt (a row this list wrote whose latest receipt is a withdrawal or reversal is named latest_receipt_withdrawal while still active, and withdrawn_not_shown, outside the cohort, once its status is not active; withdrawn and written again counts as written), unchanged since, equal to the receipt, registration active with year, basis by family and codes, audience, manual locks, the receipt''s latest validator outcome valid or missing only consumer_showing). Opens the search gate through security.fee_schedule_search_gate_open_v1 only when the source has no gate row and every row passes; names each failing row otherwise. p_open false: answer only.';
revoke all on function security.fee_schedule_prepublication_proof_v1(uuid, uuid[], text, boolean) from public, anon, authenticated;
grant execute on function security.fee_schedule_prepublication_proof_v1(uuid, uuid[], text, boolean) to service_role;

-- 2. The statement trigger marks each source and keeps the approved-gate branch; a source with no gate row waits for the end of the run.
create or replace function security.fee_schedule_gate_on_validation_tg_v1()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare s record; v_gate text; v_at timestamptz; v_due uuid[]; v_marks jsonb;
begin
  for s in select (e.detail->>'source_id')::uuid source_id, array_agg(distinct (e.detail->>'course_id')::uuid) courses,
                  array_agg(distinct (e.detail->>'course_id')::uuid) filter (where o.state = 'valid') valid_courses, min(e.detail->>'schedule') schedule,
                  max(o.id) last_outcome
             from new_rows o join pipeline.admin_control_events e on e.id = o.receipt_event_id
            where o.area = 'fees'
              and (o.state = 'valid' or (o.state = 'cannot_validate' and o.reason = 'consumer_not_showing' and o.missing = array['consumer_showing']::text[]))
              and e.area = 'fees' and e.action = 'pilot_write_v1' and e.detail->>'method' = 'schedule_verified'
              and e.detail->>'source_id' is not null and e.detail->>'course_id' is not null
            group by 1 loop
    begin
      -- part 3: mark the source for the end of the run (transaction-local; undone with the transaction or its savepoint): its last qualifying outcome and its courses
      v_marks := coalesce(nullif(current_setting('cf247.fee_gate_marks', true), '')::jsonb, '{}'::jsonb);
      v_marks := jsonb_set(v_marks, array[s.source_id::text], jsonb_build_object(
                   'last', greatest(coalesce((v_marks->s.source_id::text->>'last')::bigint, 0), s.last_outcome),
                   'schedule', coalesce(v_marks->s.source_id::text->>'schedule', s.schedule),
                   'courses', (select coalesce(jsonb_agg(distinct c), '[]'::jsonb)
                                 from (select jsonb_array_elements_text(coalesce(v_marks->s.source_id::text->'courses', '[]'::jsonb)) c
                                       union select x::text from unnest(s.courses) x) u)));
      perform set_config('cf247.fee_gate_marks', v_marks::text, true);

      select g.gate_status, g.approved_at into v_gate, v_at from search.enrichment_source_gates g
       where g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition' and g.source_id = s.source_id;
      if v_gate = 'approved' then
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
      end if;  -- no gate row: the proof runs once at the end of the run (fee_schedule_gate_after_run); a blocked or not-approved gate: nothing
    exception when others then  -- fixed: the gate step never stops the validator's insert; the next outcome tries again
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
  'CF-247 s2071, s2205 (part 3): after the validation outcomes of verified fee-schedule receipts that are valid or missing only consumer_showing: marks each source for the end of the run (its last such outcome and its courses; transaction-local), and under an approved gate queues a valid course as before and a course still not showing once after the gate opened; with no gate row the pre-publication proof runs once at the end of the run (trigger fee_schedule_gate_after_run); a blocked gate is never touched; a failing gate step is recorded as one event with its error.';

-- 2 and 3. At the end of the run: one proof per marked source with no gate row, on that source's last outcome, reading the whole run's outcomes.
create or replace function security.fee_schedule_gate_after_run_tg_v1()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare v_mark jsonb; v_source uuid; v_courses uuid[];
begin
  select (e.detail->>'source_id')::uuid into v_source from pipeline.admin_control_events e
   where e.id = new.receipt_event_id and e.area = 'fees' and e.action = 'pilot_write_v1' and e.detail->>'method' = 'schedule_verified'
     and e.detail->>'source_id' is not null and e.detail->>'course_id' is not null;
  if v_source is null then return null; end if;
  v_mark := coalesce(nullif(current_setting('cf247.fee_gate_marks', true), '')::jsonb, '{}'::jsonb) -> v_source::text;
  -- a later outcome of the same source in this run holds the proof: only the source's last outcome runs it, once
  if v_mark is not null and new.id < coalesce((v_mark->>'last')::bigint, 0) then return null; end if;
  begin
    if exists (select 1 from search.enrichment_source_gates g
                where g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition' and g.source_id = v_source) then
      return null;  -- only a source with no gate row is proved here; the approved branch ran in the statement trigger; a blocked gate is never touched
    end if;
    select array_agg(x::uuid) into v_courses from jsonb_array_elements_text(coalesce(v_mark->'courses', '[]'::jsonb)) x;
    perform security.fee_schedule_prepublication_proof_v1(v_source, v_courses, coalesce(v_mark->>'schedule', 'schedule') || ' validator run', true);
  exception when others then  -- fixed: the gate step never stops the validator's run from committing; the next run tries again
    begin
      insert into pipeline.admin_control_events (area, action, target, detail)
      values ('fees', 'fee_schedule_prepublication_proof', v_source::text,
              jsonb_build_object('verdict', 'pre_publication', 'outcome', 'error', 'source_id', v_source, 'error', left(sqlerrm, 300), 'sqlstate', sqlstate,
                                 'ref', left(coalesce(v_mark->>'schedule', ''), 200), 'by', 'CF-247 s2205 FeeSchedule-PublishOrder (end of run)'));
    exception when others then null;  -- fixed: recording the error never stops the commit either
    end;
  end;
  return null;
end $function$;
comment on function security.fee_schedule_gate_after_run_tg_v1() is
  'CF-247 s2205 FeeSchedule-PublishOrder (part 3): deferred to the end of the validator run''s transaction (constraint trigger fee_schedule_gate_after_run on pipeline.pilot_write_outcomes): for a verified fee-schedule receipt''s outcome that is valid or missing only consumer_showing, and only the last such outcome of its source in the run, runs the pre-publication proof of that source when it has no gate row, so the proof reads the whole run''s outcomes and runs once per source per run. Records a failing step as one event; never stops the commit.';
revoke all on function security.fee_schedule_gate_after_run_tg_v1() from public, anon, authenticated;

do $tg$
begin
  execute $c$create constraint trigger fee_schedule_gate_after_run after insert on pipeline.pilot_write_outcomes
    deferrable initially deferred for each row
    when (new.area = 'fees' and (new.state = 'valid' or (new.state = 'cannot_validate' and new.reason = 'consumer_not_showing'
                                                         and new.missing = array['consumer_showing']::text[])))
    execute function security.fee_schedule_gate_after_run_tg_v1()$c$;
end $tg$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.fee_schedule_gate_after_run_tg_v1', 'L3 publish', 'Fees', 'Runs a fee list source''s pre-publication proof once at the end of a validator run (s2205 part 3)', 'active', '{}'::text[], 's2205', 'FeeSchedule-PublishOrder part 3; COORD-S1 release 278, release 280')
on conflict do nothing;

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.fee_schedule_prepublication_proof_v1(uuid,uuid[],text,boolean)'::regprocedure);
        t text := pg_get_functiondef('security.fee_schedule_gate_on_validation_tg_v1()'::regprocedure);
begin
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception 's2205 part 3 read-back: the validator md5 changed'; end if;
  if md5(pg_get_functiondef('security.fee_schedule_search_gate_open_v1(uuid,uuid[],text)'::regprocedure)) <> 'a7cc02ffaf65781091a46f63fea45340' then
    raise exception 's2205 part 3 read-back: the gate helper changed'; end if;
  if d !~ 'withdrawn_not_shown' or d !~ 'latest_receipt_withdrawal' or d !~ 'security\.fee_basis_family_v1\(f\.basis\)' then
    raise exception 's2205 part 3 read-back: the proof is not the part 3 body'; end if;
  if t ~ 'fee_schedule_prepublication_proof_v1\(' or t !~ 'cf247\.fee_gate_marks' then
    raise exception 's2205 part 3 read-back: the statement trigger still runs the proof or does not mark'; end if;
  if not exists (select 1 from pg_trigger where tgname = 'fee_schedule_gate_after_run' and tgrelid = 'pipeline.pilot_write_outcomes'::regclass
                   and tgdeferrable and tginitdeferred and tgenabled = 'O') then
    raise exception 's2205 part 3 read-back: the end-of-run trigger is not in place, deferred'; end if;
  if not exists (select 1 from pg_trigger where tgname = 'fee_schedule_gate_on_validation' and tgrelid = 'pipeline.pilot_write_outcomes'::regclass and tgenabled = 'O') then
    raise exception 's2205 part 3 read-back: the statement trigger is not in place'; end if;
end $rb$;
