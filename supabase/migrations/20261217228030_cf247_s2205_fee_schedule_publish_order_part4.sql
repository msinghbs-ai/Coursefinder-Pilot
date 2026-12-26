-- CF-247 s2205 FeeSchedule-PublishOrder part 4 (COORD-S1 release 283 section 1, 27 Dec 2026 07:24 AEDT; approved by COORD-S1 under the Platform Admin's
-- 26 Dec 2026 22:44 delegation, item 2; general engine fix). Generic engine; no university, source, address, code, amount or year in this file.
-- Defect in part 3 (20261217227990): the first CASE branch named a row withdrawn_not_shown (out of the cohort) when its latest receipt was ANY action
-- other than pilot_write_v1 whose after.status was not active (or missing) and the row was not active. A held row (for example unverified after a
-- re-verification, or a basis correction with no after.status) could therefore leave a list's cohort, and the gate could open without it.
-- Now:
--   * a row leaves the cohort (withdrawn_not_shown) only when its latest receipt is a withdrawal by contract: its action is one of the setting
--     fees.cohort_withdrawal_actions (G2; label, unit, used_by; changed on Settings with a reason) and the row is not active. No action set: no row leaves;
--   * any other receipt on a row that is not active keeps it blocking as held_row_<status>, a missing after.status included;
--   * a restore (any action not in the setting) makes the row judged again; an active row whose latest receipt says it is not active still blocks
--     (latest_receipt_withdrawal), as before.
-- security.fee_schedule_prepublication_proof_v1 is replaced by its part 3 body (live md5 290e074c, read 27 Dec 2026) with these lines only. The two
-- trigger functions, the gate opener, the s2071 helper and the validator (md5 1c92e4ad) are not touched.
-- G3 untouched. Nothing dropped or deleted. One new setting; no table or job. No temporary objects. Spend: none.
-- Replaces: security.fee_schedule_prepublication_proof_v1 body (part 3, md5 290e074c; same signature)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2205-fee-schedule-publish-order-contract.spec.mjs; rolled-back database test supabase/tests/s2205_fee_schedule_publish_order.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definition

do $pre$
begin
  if md5(pg_get_functiondef('security.fee_schedule_prepublication_proof_v1(uuid,uuid[],text,boolean)'::regprocedure)) <> '290e074ce50964b33476a855becf404e' then
    raise exception 's2205 part 4: the live proof is not the part 3 body'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'fees.cohort_withdrawal_actions', 'Fee lists: receipt actions that withdraw a row from a list''s cohort',
        'A fee row that is not active leaves its fee list''s publication cohort only when its latest receipt has one of these actions (a withdrawal by contract). Any other receipt on a row that is not active keeps the list''s gate shut (held_row_<status>).',
        'list', '["value_withdraw"]'::jsonb, null, null, 'actions', 1118, 'CF-247 s2205 FeeSchedule-PublishOrder part 4 (COORD-S1 release 283 section 1): security.value_withdraw_v1''s own action',
        'Job sizes', 'security.fee_schedule_prepublication_proof_v1 (s2205 part 4)')
on conflict (toolset_key, key) do nothing;

create or replace function security.fee_schedule_prepublication_proof_v1(p_source uuid, p_courses uuid[] default null, p_ref text default null,
                                                                         p_open boolean default true)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_gate text; v_lock_entity text; v_lock_fields text[]; v_retired text[]; v_n int; v_rows jsonb; v_block jsonb; v_courses uuid[];
        v_digest text; v_last text; v_open jsonb; v_event bigint; v_outcome text; v_wd jsonb; v_wd_actions text[];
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
  -- part 4 (release 283 section 1): the receipt actions that are a withdrawal by contract are a setting (G2); none set, no row leaves the cohort
  v_wd_actions := coalesce(security.pipeline_list_v1('fees.cohort_withdrawal_actions', '[]'::jsonb), '{}'::text[]);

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
               -- part 4 (release 283 section 1): only a withdrawal by contract (its action in fees.cohort_withdrawal_actions) takes a row out of the cohort;
               -- every other receipt on a row that is not active keeps it blocking as held_row_<status>, a missing after.status included
               when la.id is not null and la.action <> 'pilot_write_v1' and la.action = any (v_wd_actions)
                    and coalesce(la.after_status, '') <> 'active' and f.status <> 'active' then 'withdrawn_not_shown'
               when la.id is not null and la.action <> 'pilot_write_v1' and f.status <> 'active' then 'held_row_' || f.status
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
  'CF-247 s2205 FeeSchedule-PublishOrder (part 3; part 4: only a withdrawal by contract, fees.cohort_withdrawal_actions, leaves the cohort; any other receipt on a row that is not active blocks as held_row_<status>): verdict (a), the pre-publication proof of a fee list source''s whole active and held provider_current_tuition cohort, each row judged by its latest receipt (a row this list wrote whose latest receipt is a withdrawal or reversal is named latest_receipt_withdrawal while still active, and withdrawn_not_shown, outside the cohort, once its status is not active; withdrawn and written again counts as written), unchanged since, equal to the receipt, registration active with year, basis by family and codes, audience, manual locks, the receipt''s latest validator outcome valid or missing only consumer_showing). Opens the search gate through security.fee_schedule_search_gate_open_v1 only when the source has no gate row and every row passes; names each failing row otherwise. p_open false: answer only.';

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.fee_schedule_prepublication_proof_v1(uuid,uuid[],text,boolean)'::regprocedure);
begin
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception 's2205 part 4 read-back: the validator md5 changed'; end if;
  if position('la.action = any (v_wd_actions)' in d) = 0 or position('security.pipeline_list_v1(''fees.cohort_withdrawal_actions''' in d) = 0 then
    raise exception 's2205 part 4 read-back: the withdrawal is not judged by contract'; end if;
  if position('when la.id is not null and la.action <> ''pilot_write_v1'' and f.status <> ''active'' then ''held_row_'' || f.status' in d) = 0 then
    raise exception 's2205 part 4 read-back: a held row does not block'; end if;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'fees.cohort_withdrawal_actions' and jsonb_typeof(value) = 'array') then
    raise exception 's2205 part 4 read-back: the setting is missing'; end if;
end $rb$;
