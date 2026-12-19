-- CF-247 s2066 Engine-FeeScheduleOpenSearchGate (Platform Admin, approved by name in writing, 19 Dec 2026 16:03 and 16:12 AEDT; admin #3857, COORD-S1
-- releases 44 and 45, #3860). The verified fee-schedule writer opens its own source's search gate, as the other fee writers already do
-- (public.svc_fee_ai_record, the coverage admission, security.layer4_tuition_gate_open_v1): validated schedule fees then reach the search document,
-- the Website headline tuition and the search filters.
--   * security.fee_schedule_search_gate_open_v1(source, courses, ref): for an active provider_fee_schedule source with a qualified international_fee
--     qualification, inserts the approved courses / provider_current_tuition gate when the source has none; never over a blocked gate (returns
--     gate_blocked and queues nothing); idempotent (already_open leaves the row as it is). When the gate is open (opened or already_open) it queues
--     search.course_refresh_request_v1 for the courses the apply wrote. Returns opened, already_open, gate_blocked, not_qualified or no_courses.
--   * public.svc_fee_schedule_apply_verified_v1 (guarded edit): after its receipts, when it wrote rows, it calls the helper and returns its answer as
--     search_gate. Nothing else in the writer changes. Other fee writers are not touched.
-- Generic engine only: no university, source, address, amount or date here.
-- Replaces: nothing (the writer had no gate step)
-- Retires: nothing

create or replace function security.fee_schedule_search_gate_open_v1(p_source uuid, p_courses uuid[], p_ref text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_status text; v_queued int := 0; v_outcome text;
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
            'CF-247 s2066 Engine-FeeScheduleOpenSearchGate; Platform Admin 19 Dec 2026 16:03 AEDT (admin #3857): first validated verified schedule apply (' || left(coalesce(p_ref, 'schedule'), 120) || ')',
            now(), now(), now())
    on conflict (projection_code, domain_code, source_id) do nothing;
    v_outcome := 'opened';
  end if;
  v_queued := search.course_refresh_request_v1(p_courses, 'fee schedule ' || left(coalesce(p_ref, ''), 80));
  return jsonb_build_object('outcome', v_outcome, 'queued', v_queued);
end $f$;
comment on function security.fee_schedule_search_gate_open_v1(uuid, uuid[], text) is
  'CF-247 s2066 Engine-FeeScheduleOpenSearchGate: opens a qualified fee-schedule source''s courses/provider_current_tuition search gate on its first validated verified apply (never over a blocked gate; idempotent) and queues the search refresh of the written courses.';
revoke all on function security.fee_schedule_search_gate_open_v1(uuid, uuid[], text) from public;

do $m$
declare d text;
  a1 text := $o$  v_scope jsonb;  -- CF-247 s2024$o$;
  b1 text := $o$  v_search_gate jsonb;  -- CF-247 s2066 Engine-FeeScheduleOpenSearchGate
  v_scope jsonb;  -- CF-247 s2024$o$;
  a2 text := $o$  return jsonb_build_object('applied',jsonb_array_length(written),'receipts',written,'native_result',native_result,$o$;
  b2 text := $o$  -- CF-247 s2066 Engine-FeeScheduleOpenSearchGate: the source's search gate opens on its first validated apply, then the written courses refresh
  if cardinality(courses) > 0 then v_search_gate := security.fee_schedule_search_gate_open_v1(fee_source.id, courses, p_schedule); end if;
  return jsonb_build_object('applied',jsonb_array_length(written),'receipts',written,'native_result',native_result,'search_gate',v_search_gate,$o$;
begin
  d := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
  if md5(d) <> '87e9698b23e263ab37e55d13e8da00a1' then raise exception 's2066: svc_fee_schedule_apply_verified_v1 is not the expected live body'; end if;
  if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 or (length(d) - length(replace(d, a2, ''))) / length(a2) <> 1 then
    raise exception 's2066: svc_fee_schedule_apply_verified_v1 anchors not found once'; end if;
  execute replace(replace(d, a1, b1), a2, b2);
end $m$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.fee_schedule_search_gate_open_v1', 'L3 publish', 'Fees', 'Opens a qualified fee-schedule source''s search gate on its first validated apply (s2066)', 'active', '{}'::text[], 's2066 Engine-FeeScheduleOpenSearchGate', 'Platform Admin 19 Dec 2026 16:03, admin #3857')
on conflict do nothing;

-- read-back
do $rb$
declare d text;
begin
  d := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
  if d !~ 's2066 Engine-FeeScheduleOpenSearchGate' or d !~ 'fee_schedule_search_gate_open_v1\(fee_source\.id, courses, p_schedule\)' then
    raise exception 's2066 read-back: the writer does not open its gate'; end if;
end $rb$;
