-- CF-247 s2071: correction under the approved name Engine-FeeScheduleOpenSearchGate (Platform Admin 19 Dec 2026 16:03 and 16:12 AEDT, admin #3857), as
-- PC-V743-AU53-36 (19 Dec 2026 20:16) requires and UNTETHER-01 release 50 keeps open: the search gate opens only after the per-receipt validation outcome,
-- and the winning gate row is re-read on an insert conflict.
--   * public.svc_fee_schedule_apply_verified_v1 (guarded edit): no longer opens the gate when it writes; it reports search_gate = after_validation.
--   * security.fee_schedule_search_gate_open_v1 (replaced, guarded on its live source): after "insert … on conflict do nothing" it re-reads the gate row;
--     it reports opened only when its own insert won, already_open when an approved row was there, and gate_<status> (nothing queued) when another
--     writer's blocked row won.
--   * security.fee_schedule_gate_on_validation_tg_v1 + statement trigger fee_schedule_gate_on_validation on pipeline.pilot_write_outcomes: for each new
--     outcome in state valid whose receipt is a verified fee-schedule write (area fees, action pilot_write_v1, method schedule_verified), the receipt's
--     own source is opened through the helper and only the validated courses are queued for refresh. Other states (cannot_validate, invalid, …) open
--     nothing. A failure here never stops the validator's insert. The validator's own functions (and so its md5) are not touched.
-- Generic engine only: no university, source, address, amount or date here.
-- Replaces: the gate opening at write time in public.svc_fee_schedule_apply_verified_v1 (s2066)
-- Retires: nothing

do $g$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'security.fee_schedule_search_gate_open_v1(uuid,uuid[],text)'::regprocedure) <> '01e7983eb4b4c8642771a85d18d04b35' then
    raise exception 's2071: fee_schedule_search_gate_open_v1 is not the expected live body'; end if;
end $g$;

create or replace function security.fee_schedule_search_gate_open_v1(p_source uuid, p_courses uuid[], p_ref text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_status text; v_queued int := 0; v_outcome text; v_ins int := 0;
begin
  if p_source is null or p_courses is null or cardinality(p_courses) = 0 then return jsonb_build_object('outcome', 'no_courses'); end if;
  if not exists (select 1 from pipeline.sources s where s.id = p_source and s.source_type = 'provider_fee_schedule' and s.status = 'active'
                   and exists (select 1 from pipeline.course_fact_source_qualifications q where q.source_id = s.id
                                 and q.qualification_status = 'qualified' and 'international_fee' = any (q.admitted_domains))) then
    return jsonb_build_object('outcome', 'not_qualified');
  end if;
  select g.gate_status into v_status from search.enrichment_source_gates g
   where g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition' and g.source_id = p_source for update;
  if v_status = 'approved' then v_outcome := 'already_open';
  elsif v_status is not null then return jsonb_build_object('outcome', 'gate_' || v_status, 'queued', 0);  -- never over a blocked gate
  else
    insert into search.enrichment_source_gates (projection_code, domain_code, source_id, gate_status, approval_ref, approved_at, created_at, updated_at)
    values ('courses', 'provider_current_tuition', p_source, 'approved',
            'CF-247 s2066/s2071 Engine-FeeScheduleOpenSearchGate; Platform Admin 19 Dec 2026 16:03 AEDT (admin #3857): first validated verified schedule receipt (' || left(coalesce(p_ref, 'schedule'), 120) || ')',
            now(), now(), now())
    on conflict (projection_code, domain_code, source_id) do nothing;
    get diagnostics v_ins = row_count;
    -- s2071 (PC AU53-36): re-read the winning row; another writer's row may have won the conflict
    select g.gate_status into v_status from search.enrichment_source_gates g
     where g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition' and g.source_id = p_source;
    if v_status is distinct from 'approved' then return jsonb_build_object('outcome', 'gate_' || coalesce(v_status, 'missing'), 'queued', 0); end if;
    v_outcome := case when v_ins = 1 then 'opened' else 'already_open' end;
  end if;
  v_queued := search.course_refresh_request_v1(p_courses, 'fee schedule ' || left(coalesce(p_ref, ''), 80));
  return jsonb_build_object('outcome', v_outcome, 'queued', v_queued);
end $f$;
comment on function security.fee_schedule_search_gate_open_v1(uuid, uuid[], text) is
  'CF-247 s2066, corrected s2071: opens a qualified fee-schedule source''s courses/provider_current_tuition search gate (never over a blocked gate; the winning row is re-read after an insert conflict) and queues the refresh of the given courses. Called after a valid per-receipt validation outcome.';
revoke all on function security.fee_schedule_search_gate_open_v1(uuid, uuid[], text) from public;

create or replace function security.fee_schedule_gate_on_validation_tg_v1()
returns trigger language plpgsql security definer set search_path to '' as $f$
declare s record;
begin
  for s in select (e.detail->>'source_id')::uuid source_id, array_agg(distinct (e.detail->>'course_id')::uuid) courses, min(e.detail->>'schedule') schedule
             from new_rows o join pipeline.admin_control_events e on e.id = o.receipt_event_id
            where o.state = 'valid' and e.area = 'fees' and e.action = 'pilot_write_v1' and e.detail->>'method' = 'schedule_verified'
              and e.detail->>'source_id' is not null and e.detail->>'course_id' is not null
            group by 1 loop
    begin
      perform security.fee_schedule_search_gate_open_v1(s.source_id, s.courses, coalesce(s.schedule, 'schedule') || ' validated');
    exception when others then null;  -- fixed: the gate step never stops the validator's insert; the next valid outcome tries again
    end;
  end loop;
  return null;
end $f$;
comment on function security.fee_schedule_gate_on_validation_tg_v1() is
  'CF-247 s2071: after a valid validation outcome of a verified fee-schedule receipt, opens that receipt''s source search gate through security.fee_schedule_search_gate_open_v1 and queues the validated courses for refresh.';

create or replace trigger fee_schedule_gate_on_validation after insert on pipeline.pilot_write_outcomes
  referencing new table as new_rows for each statement execute function security.fee_schedule_gate_on_validation_tg_v1();

do $m$
declare d text;
  a1 text := $o$  if cardinality(courses) > 0 then v_search_gate := security.fee_schedule_search_gate_open_v1(fee_source.id, courses, p_schedule); end if;$o$;
  b1 text := $o$  -- CF-247 s2071 (PC AU53-36): the gate opens after each receipt's validation outcome (trigger fee_schedule_gate_on_validation), not at write time
  if cardinality(courses) > 0 then v_search_gate := jsonb_build_object('outcome', 'after_validation'); end if;$o$;
begin
  d := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
  if md5(d) <> 'bb04c35f9c5350606e2f1f2fcfbb43a4' then raise exception 's2071: svc_fee_schedule_apply_verified_v1 is not the expected live body'; end if;
  if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 then raise exception 's2071: writer anchor not found once'; end if;
  execute replace(d, a1, b1);
end $m$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.fee_schedule_gate_on_validation_tg_v1', 'L3 publish', 'Fees', 'Opens a fee-schedule source''s search gate after a valid receipt validation (s2071)', 'active', '{}'::text[], 's2071', 'Correction under #3857; PC AU53-36')
on conflict do nothing;

-- read-back
do $rb$
begin
  if pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) ~ 'fee_schedule_search_gate_open_v1\(' then
    raise exception 's2071 read-back: the writer still opens the gate'; end if;
  if not exists (select 1 from pg_trigger where tgname = 'fee_schedule_gate_on_validation' and tgrelid = 'pipeline.pilot_write_outcomes'::regclass) then
    raise exception 's2071 read-back: no validation trigger'; end if;
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception 's2071 read-back: the validator md5 changed'; end if;
end $rb$;
