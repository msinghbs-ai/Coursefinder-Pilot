-- CF-247 s2391 ReaderGap-Answer (COORD-S1 release 696 section 3, under PA-2027-01-01-2014; design docs/platform/globaled-pim/v7.4/READER-GAP-QUEUE-V743.md section 2; author lane S2-Build-2).
-- Generic engine: no university, country, address, amount or year.
--   The one way a line of the list of missing readers (security.reader_gap_cells_v1) gets a person's finding, with its proof:
--   * not_published: the stored page of that institution where the field was looked for, and the day to look again;
--   * blocked: what blocks it (robots, challenge_page, protected_file) and the institution's stored page or the address that is blocked;
--   * engine_gap: the name of the change that is needed and at least one other institution with the same case.
--   A reader that works cannot be answered away; whoever holds the claim on the line cannot answer it; an answer is taken back by the same route. Each step leaves a receipt with what stood there before.
--   The row lies in pipeline.gap_register with state approved, never open: security.engine_pilot_start_v1 takes every open row of a university and starts a pilot on it.
-- It writes nothing in the catalogue, switches nothing, asks no page. A day to look again that has come ends the answer by itself: the list reads it so.
-- Consumer API: untouched (G3).
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2391-reader-gap-answer-contract.spec.mjs; rolled-back database test supabase/tests/s2391_reader_gap_answer.sql

set local lock_timeout = '10s';  -- fixed: lock wait of this file

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'reader_gap.look_again_days_max', 'Missing readers: look again within',
   'The longest time a finding "not published" or "blocked" may close a line of the list of missing readers before someone looks again.',
   'number', to_jsonb(365), 1, 1095, 'days', 904, 'CF-247 s2391: ReaderGap-Answer', 'Admit now', 'security.reader_gap_answer_v1')
on conflict do nothing;

create function security.reader_gap_answer_v1(p_args jsonb, p_by text) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare
  a jsonb := coalesce(p_args, '{}'::jsonb); v_by text := nullif(btrim(coalesce(p_by, '')), ''); v_do text := coalesce(a->>'action', 'record'); v_answer text := a->>'answer'; v_cause text := nullif(btrim(coalesce(a->>'cause', '')), '');
  v_prov uuid; v_ev uuid; v_others uuid[]; v_on date; v_max int := greatest(1, security.pipeline_num_v1('reader_gap.look_again_days_max', 365)::int); c record; v_old pipeline.gap_register; v_new pipeline.gap_register; v_proof jsonb; v_receipt bigint;
begin
  begin
    v_prov := (a->>'provider_id')::uuid; v_ev := (a->>'evidence_id')::uuid; v_on := (a->>'look_again_on')::date;
    v_others := array(select distinct x::uuid from jsonb_array_elements_text(case when jsonb_typeof(a->'also_seen_at') = 'array' then a->'also_seen_at' else '[]'::jsonb end) x);
  exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then raise exception 'INVALID_INPUT: provider_id, evidence_id and also_seen_at are ids; look_again_on is a date' using errcode = '22023'; end;
  if v_by is null then raise exception 'INVALID_INPUT: the reviewer names himself' using errcode = '22023'; end if;
  if v_do not in ('record', 'withdraw') then raise exception 'INVALID_INPUT: action is record or withdraw' using errcode = '22023'; end if;
  if v_cause is null then raise exception 'INVALID_INPUT: cause is missing' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('reader_gap_answer/' || coalesce(v_prov::text, '') || '/' || coalesce(a->>'field', ''), 0));
  select g.* into v_old from pipeline.gap_register g where g.gap_kind = 'reader_cell' and g.scope_kind = 'university' and g.scope_key = v_prov::text and g.module = a->>'field' and g.source_key = 'reader_gap_answer' for update;

  if v_do = 'withdraw' then
    if v_old.id is null or v_old.state <> 'approved' then raise exception 'INVALID_INPUT: no answer stands on this line' using errcode = '22023'; end if;
    update pipeline.gap_register g set state = 'closed', last_seen = now() where g.id = v_old.id returning g.* into v_new;
  else
    select k.* into c from security.reader_gap_cells_v1() k where k.provider_id = v_prov and k.field = a->>'field';
    if c.provider_id is null then raise exception 'INVALID_INPUT: the list has no such line' using errcode = '22023'; end if;
    if c.state = 'works' then raise exception 'INVALID_INPUT: this reader works' using errcode = '22023'; end if;
    if lower(btrim(c.owner)) = lower(v_by) then raise exception 'INVALID_INPUT: whoever works the line does not review it' using errcode = '22023'; end if;
    if v_answer is null or v_answer not in ('engine_gap', 'not_published', 'blocked') then raise exception 'INVALID_INPUT: answer is engine_gap, not_published or blocked' using errcode = '22023'; end if;
    if v_ev is not null and not exists (select 1 from pipeline.evidence_artifacts e where e.id = v_ev and e.content_hash is not null and (pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = v_prov
         or exists (select 1 from pipeline.coverage_course_pages p where p.evidence_id = e.id and p.provider_id = v_prov))) then raise exception 'INVALID_INPUT: the proof is not a stored page of this institution' using errcode = '22023'; end if;
    if v_answer = 'engine_gap' then
      if nullif(btrim(coalesce(a->>'change_name', '')), '') is null then raise exception 'INVALID_INPUT: an engine gap names the change it needs' using errcode = '22023'; end if;
      if not exists (select 1 from unnest(v_others) o where o <> v_prov) or exists (select 1 from unnest(v_others) o where not exists (select 1 from catalogue.providers p where p.id = o and p.lifecycle_status = 'active')) then
        raise exception 'INVALID_INPUT: an engine gap is seen at another active institution too' using errcode = '22023'; end if;
    else
      if v_on is null or v_on <= current_date or v_on > current_date + v_max then raise exception 'INVALID_INPUT: look_again_on is a day from tomorrow to % days ahead', v_max using errcode = '22023'; end if;
      if v_answer = 'not_published' and v_ev is null then raise exception 'INVALID_INPUT: not published needs the stored page as proof' using errcode = '22023'; end if;
      if v_answer = 'blocked' and coalesce(a->>'blocked_by', '') not in ('robots', 'challenge_page', 'protected_file') then raise exception 'INVALID_INPUT: blocked_by is robots, challenge_page or protected_file' using errcode = '22023'; end if;
      if v_answer = 'blocked' and v_ev is null and coalesce(a->>'address', '') !~* '^https?://[^[:space:]]+$' then raise exception 'INVALID_INPUT: blocked needs the stored page or the address' using errcode = '22023'; end if;
    end if;
    v_proof := jsonb_strip_nulls(jsonb_build_object('answer', v_answer, 'cause', v_cause, 'evidence_id', v_ev, 'reviewed_by', v_by, 'state_before', c.state,
      'look_again_on', case when v_answer <> 'engine_gap' then to_char(v_on, 'YYYY-MM-DD') end, 'blocked_by', case when v_answer = 'blocked' then a->>'blocked_by' end, 'address', case when v_answer = 'blocked' then a->>'address' end,
      'change_name', case when v_answer = 'engine_gap' then btrim(a->>'change_name') end, 'also_seen_at', case when v_answer = 'engine_gap' then to_jsonb(v_others) end));
    insert into pipeline.gap_register as g (gap_kind, scope_kind, scope_key, provider_id, module, evidence, opened_by, source_key, state)
    values ('reader_cell', 'university', v_prov::text, v_prov, a->>'field', v_proof, v_by, 'reader_gap_answer', 'approved')
    on conflict (gap_kind, scope_kind, scope_key, module, source_key) do update
      set evidence = excluded.evidence, opened_by = excluded.opened_by, opened_at = case when g.state = 'approved' then g.opened_at else now() end, state = 'approved', last_seen = now() returning g.* into v_new;
  end if;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('readers', 'reader_gap_' || v_do, v_prov::text || '/' || (a->>'field'), jsonb_build_object('by', v_by, 'cause', v_cause, 'gap_id', v_new.id, 'before', case when v_old.id is not null then jsonb_build_object('state', v_old.state, 'evidence', v_old.evidence) end,
    'after', jsonb_build_object('state', v_new.state, 'evidence', v_new.evidence), 'reverse', case v_do when 'record' then 'action withdraw on the same line' else 'record the answer under before again' end), auth.uid()) returning id into v_receipt;
  return jsonb_build_object('gap_id', v_new.id, 'receipt_id', v_receipt, 'provider_id', v_prov, 'field', a->>'field', 'answer', v_new.evidence->>'answer', 'stands', v_new.state = 'approved', 'look_again_on', v_new.evidence->>'look_again_on');
end $function$;

create function public.admin_reader_gap_answer_v1(p_args jsonb) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Signed Platform Admin required' using errcode = '42501'; end if;
  return security.reader_gap_answer_v1(p_args, 'admin ' || auth.uid()::text);
end $function$;

create function public.svc_reader_gap_answer_v1(p_args jsonb) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return security.reader_gap_answer_v1(p_args, p_args->>'reviewed_by');
end $function$;

comment on function security.reader_gap_answer_v1(jsonb, text) is 'CF-247 s2391: a person''s finding on one line of the list of missing readers (engine_gap, not_published, blocked) with its proof, or its withdrawal; a receipt each time. Writes nothing in the catalogue.';
comment on function public.admin_reader_gap_answer_v1(jsonb) is 'CF-247 s2391: security.reader_gap_answer_v1 for the Platform Admin';
comment on function public.svc_reader_gap_answer_v1(jsonb) is 'CF-247 s2391: security.reader_gap_answer_v1 for the service; the reviewer stands in reviewed_by';

revoke all on function security.reader_gap_answer_v1(jsonb, text), public.admin_reader_gap_answer_v1(jsonb), public.svc_reader_gap_answer_v1(jsonb) from public, anon, authenticated, service_role;
grant execute on function public.admin_reader_gap_answer_v1(jsonb) to authenticated;
grant execute on function public.svc_reader_gap_answer_v1(jsonb) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.reader_gap_answer_v1', 'Operations', 'Readers', 'Records or takes back a person''s finding on a line of the list of missing readers', 'active', '{}', 's2391', 'READER-GAP-QUEUE-V743.md section 2')
on conflict do nothing;
