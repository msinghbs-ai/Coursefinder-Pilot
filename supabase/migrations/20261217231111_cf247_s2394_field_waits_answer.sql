-- CF-247 s2394 FieldWaits-ForPass, part 2 of 3 (Platform Admin, 2 January 2027 16:44 and 17:18: way A; DELIVERY-CONTRACT.md section 5, engine test 1; author lane S2-Build). Database only. Stands on s2393.
-- Generic engine: no university, country, course or value is written here.
--   s2393 proposes a proved value of a named field and waits. This part is the reviewer's side:
--   (1) public.svc_admit_now_waiting_v1: the lines of one university (or all), with the whole value, the sentence, the page and the fingerprint. Reads only.
--   (2) public.svc_admit_now_pass_v1: one list of answers in one call, PASS or HOLD, each with the line's own fingerprint. Another fingerprint is not taken: an answer covers exactly the value that was read. A HOLD needs its
--       reason. An answer may be changed until the value is written. It writes no catalogue value: the next run of the field does, through the field's own writer.
--   (3) who may answer: the names in admit_now.pass_reviewers; never the lane that asked for the value.
--   Each call leaves one receipt with every answer and every refusal by name.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job. No temporary objects. Nothing is admitted by this file. Spend: none.
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2394-field-waits-answer-contract.spec.mjs; rolled-back database test supabase/tests/s2394_field_waits_answer.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if to_regclass('pipeline.admit_now_waiting_values') is null then raise exception 's2394 pre-flight: s2393 goes first'; end if;
  perform set_config('s2394.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
select 'pipeline', v.key, v.label, v.help, v.kind, v.value::jsonb, v.lo, v.hi, v.unit, v.sort, 'CF-247 s2394 FieldWaits-ForPass: starting value', 'Admit now', 'public.svc_admit_now_pass_v1 (s2394)', now()
  from (values
    ('admit_now.pass_reviewers', 'Admit now: who may pass a waiting value', 'The names of the reviewers who may answer PASS or HOLD on a value that waits. The lane that asked for a value can never answer it itself.', 'list', '["acceptance"]', null, null, 'reviewers', 903),
    ('admit_now.pass_lines_per_call', 'Admit now: waiting values in one call', 'The most lines read or answered in one call.', 'number', '200', 1, 1000, 'lines', 904)) v(key, label, help, kind, value, lo, hi, unit, sort)
on conflict (toolset_key, key) do nothing;

create function public.svc_admit_now_waiting_v1(p_provider uuid default null, p_field text default null, p_state text default 'waiting', p_after bigint default 0, p_limit integer default null)
returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2394: the waiting values, the oldest first, as a reviewer needs them. Reads only
declare v_max integer := greatest(1, security.pipeline_num_v1('admit_now.pass_lines_per_call', 200)::integer); v jsonb; v_n integer;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select count(*) into v_n from pipeline.admit_now_waiting_values w where (p_provider is null or w.provider_id = p_provider) and (p_field is null or w.field = p_field) and w.state = p_state;
  select coalesce(jsonb_agg(z.j order by z.id), '[]'::jsonb) into v from (
    select w.id, jsonb_build_object('id', w.id, 'university', p.canonical_name, 'provider_id', w.provider_id, 'course_id', w.course_id, 'course_code', c.course_code, 'course', coalesce(nullif(c.display_title, ''), c.canonical_title),
             'field', w.field, 'value', w.value, 'quote', w.quote, 'url', w.url, 'evidence_id', w.evidence_id, 'fingerprint', w.fingerprint, 'proposed_by', w.proposed_by, 'state', w.state,
             'since', w.first_seen_at, 'decided_by', w.decided_by, 'decision_reason', w.decision_reason) j
      from pipeline.admit_now_waiting_values w join catalogue.providers p on p.id = w.provider_id join catalogue.courses c on c.id = w.course_id
     where (p_provider is null or w.provider_id = p_provider) and (p_field is null or w.field = p_field) and w.state = p_state and w.id > coalesce(p_after, 0)
     order by w.id limit least(coalesce(p_limit, v_max), v_max)) z;
  return jsonb_build_object('state', p_state, 'total', v_n, 'lines', v);
end $function$;

create function public.svc_admit_now_pass_v1(p_reviewer text, p_answers jsonb)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2394: a reviewer's answers, each for exactly one value; writes no catalogue value
declare
  v_who text := lower(btrim(coalesce(p_reviewer, ''))); v_max integer := greatest(1, security.pipeline_num_v1('admit_now.pass_lines_per_call', 200)::integer);
  a jsonb; w pipeline.admit_now_waiting_values; v_why text; v_ans text; v_reason text; v_out jsonb := '[]'::jsonb; v_pass integer := 0; v_hold integer := 0; v_event bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not v_who = any (array(select lower(btrim(x)) from unnest(security.pipeline_list_v1('admit_now.pass_reviewers', '[]'::jsonb)) x)) then raise exception 'not a reviewer of waiting values (admit_now.pass_reviewers)' using errcode = '42501'; end if;
  if jsonb_typeof(p_answers) is distinct from 'array' or jsonb_array_length(p_answers) = 0 then raise exception 'INVALID_INPUT: give a list of answers, each with id, fingerprint and answer' using errcode = '22023'; end if;
  if jsonb_array_length(p_answers) > v_max then raise exception 'INVALID_INPUT: % answers; at most % in one call (admit_now.pass_lines_per_call)', jsonb_array_length(p_answers), v_max using errcode = '22023'; end if;
  for a in select x from jsonb_array_elements(p_answers) with ordinality t(x, n) order by n loop
    w := null; v_why := null; v_ans := upper(btrim(coalesce(a->>'answer', ''))); v_reason := nullif(btrim(coalesce(a->>'reason', '')), '');
    if pg_input_is_valid(coalesce(a->>'id', ''), 'bigint') then select * into w from pipeline.admit_now_waiting_values t where t.id = (a->>'id')::bigint for update; end if;
    v_why := case
      when w.id is null then 'UNKNOWN_LINE'
      when a->>'fingerprint' is distinct from w.fingerprint then 'ANOTHER_VALUE'
      when v_ans not in ('PASS', 'HOLD') then 'ANSWER_PASS_OR_HOLD'
      when v_ans = 'HOLD' and length(coalesce(v_reason, '')) < 8 then 'HOLD_NEEDS_ITS_REASON'  -- fixed: a reason of a few words
      when lower(w.proposed_by) = v_who then 'OWN_PROPOSAL'
      when w.state = 'written' then 'ALREADY_WRITTEN'
      when w.state = 'replaced' then 'VALUE_REPLACED' end;
    if v_why is null then
      update pipeline.admit_now_waiting_values t set state = case v_ans when 'PASS' then 'passed' else 'held' end, decided_by = v_who, decided_at = now(), decision_reason = left(v_reason, 500) where t.id = w.id;  -- fixed: a reason's width
      if v_ans = 'PASS' then v_pass := v_pass + 1; else v_hold := v_hold + 1; end if;
    end if;
    v_out := v_out || jsonb_strip_nulls(jsonb_build_object('id', a->'id', 'course_id', w.course_id, 'field', w.field, 'answer', v_ans, 'recorded', v_why is null, 'why', v_why, 'before', w.state, 'fingerprint', w.fingerprint, 'reason', left(v_reason, 500)));  -- fixed: a reason's width
  end loop;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('admission', 'admit_now_pass', v_who, jsonb_build_object('reviewer', v_who, 'passed', v_pass, 'held', v_hold, 'refused', jsonb_array_length(v_out) - v_pass - v_hold, 'answers', v_out, 'change_ref', 'CF-247 s2394',
          'reverse', 'public.svc_admit_now_pass_v1 with the other answer, until the value is written'))
  returning id into v_event;
  return jsonb_build_object('receipt', v_event, 'passed', v_pass, 'held', v_hold, 'refused', jsonb_array_length(v_out) - v_pass - v_hold, 'answers', v_out);
end $function$;

comment on function public.svc_admit_now_waiting_v1(uuid, text, text, bigint, integer) is 'CF-247 s2394: the proved values that wait for a PASS, whole, with sentence, page and fingerprint. Reads only; service only.';
comment on function public.svc_admit_now_pass_v1(text, jsonb) is 'CF-247 s2394: a reviewer''s PASS or HOLD for a list of waiting values, each by its own fingerprint; one receipt a call; writes no catalogue value. Service only.';
revoke all on function public.svc_admit_now_waiting_v1(uuid, text, text, bigint, integer), public.svc_admit_now_pass_v1(text, jsonb) from public, anon, authenticated;
grant execute on function public.svc_admit_now_waiting_v1(uuid, text, text, bigint, integer), public.svc_admit_now_pass_v1(text, jsonb) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'public.svc_admit_now_waiting_v1', 'L4 admit', 'Admission', 'Lists the proved values that wait for a PASS', 'active', '{}'::text[], 's2394', 'DELIVERY-CONTRACT.md section 5, test 1'),
  ('function', 'public.svc_admit_now_pass_v1', 'L4 admit', 'Admission', 'Records a reviewer''s PASS or HOLD for a list of waiting values', 'active', '{}'::text[], 's2394', 'DELIVERY-CONTRACT.md section 5, test 1')
on conflict do nothing;

do $post$
declare f text;
begin
  foreach f in array string_to_array('public.svc_admit_now_waiting_v1(uuid,text,text,bigint,integer) public.svc_admit_now_pass_v1(text,jsonb)', ' ') loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then raise exception 's2394 read-back: % is open to a signed-in caller', f; end if; end loop;
  if (select count(*) from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key in ('admit_now.pass_reviewers', 'admit_now.pass_lines_per_call')) <> 2 then raise exception 's2394 read-back: a setting is missing'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2394.cron') then raise exception 's2394 read-back: the active jobs changed'; end if;
end $post$;
