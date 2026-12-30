-- CF-247 s2317 AdmitNow-EntryAndDescription (approved by name: COORD-S1 release 513 section 1, on the Platform Admin's word of 30 Dec 2026, 17:52; author lane S1-Build-3; S1-Build
-- numbers, merges and deploys). Database, and one edge function (ondemand-reader-callback v1.5.11). Generic engine: no university, country, course, phrase or value is written here.
--   Admit now stops at the English scores. The writers of a course's entry wording (security.admit_now_entry_clause_v1) and description (security.admit_now_description_v1) exist and are
--   reached only by hand. The change:
--   (1) "entry_wording" and "description" are fields of Admit now, for named courses only, run only when they are named. Each course goes through the existing writer by itself, so what fails
--       there undoes that course alone. Counts are courses: filled, unchanged (it already has one), failed, or held under the writer's own reason. The unit keeps each course's outcome and
--       the receipt ids. A step stops after its time and goes on at the next course.
--   (2) before it writes entry wording, the step looks which of its courses have no signed reading on the confirmed reader build. It asks the container for those readings, of those courses
--       alone, once, by the route of s2264 (action ops_read), and waits. What is still unread after that is held as NO_SIGNED_READING, and the unit keeps what the reader answered.
--   (3) public.svc_untether_op_requests_v2: the due readings of named subjects. It is made from the live definition of svc_untether_op_requests_v1 with one more condition; v1 stays as it is
--       for calls that name none.
--   (4) a fault found on the way: a course whose bound page has no stored copy was answered ROW_VERIFIED without a clause, and the writer then refused it. It is now held as NO_BOUND_PAGE.
--   No check, proof or writer is loosened, and nothing here writes a value by itself.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule row or schedule. No temporary objects. Nothing is admitted by this file. Spend: none.
-- Replaces: security.admit_now_enqueue_v1 (md5 e14db8c5), security.admit_now_next_field_v1 (14284463), security.admit_now_field_chunk_v1 (46c76d75), security.admit_now_entry_clause_proofs_v1
--           (f1e4fc78), by exact replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2317-admit-now-entry-and-description-contract.spec.mjs; rolled-back database test supabase/tests/s2317_admit_now_entry_and_description.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.admit_now_enqueue_v1(jsonb,uuid,text)', 'e14db8c571da23fb01ffcad529367c9e'),
      ('security.admit_now_next_field_v1(uuid)', '14284463bf34a7774e69652f284b8d53'),
      ('security.admit_now_field_chunk_v1(uuid)', '46c76d7557448d8315047f05f712be19'),
      ('security.admit_now_entry_clause_proofs_v1(uuid[])', 'f1e4fc784fd41563bb7f87451a3c643a'),
      ('public.svc_untether_op_requests_v1(text,uuid,integer)', 'a8692ca28860f5916c2f245ab25a72ef')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then raise exception 's2317 pre-flight: % is not the live definition this change reads', r.f; end if;
  end loop;
  if to_regprocedure('security.admit_now_named_step_v1(uuid,text,integer)') is not null then raise exception 's2317 pre-flight: the step already exists'; end if;
  perform set_config('s2317.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

-- (1) the step of a field whose writer takes named courses
create function security.admit_now_named_step_v1(p_unit uuid, p_field text, p_upto integer)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2317: the next named courses of the unit, each by itself through the field's own writer; p_upto: go no further than this course (null: the unit's last)
declare
  u pipeline.admit_now_units; v jsonb := security.admit_now_zero_v1(); v_ids uuid[]; v_from integer; v_at integer; v_end integer; v_t0 timestamptz := clock_timestamp();
  v_secs numeric := greatest(1, security.pipeline_num_v1('admit_now.field_step_seconds', 20)); v_reason text; r jsonb; v_why text; v_msg text; v_err text; v_receipts jsonb := '[]'::jsonb; v_out jsonb := '{}'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  if u.id is null then raise exception 'INVALID_INPUT: unknown Admit now unit' using errcode = '22023'; end if;
  if coalesce(cardinality(u.course_ids), 0) = 0 then return jsonb_build_object('state', 'done', 'counts', security.admit_now_hold_v1(v, upper(p_field) || '_NEEDS_NAMED_COURSES'), 'examined', 0); end if;
  v_ids := array(select distinct x from unnest(u.course_ids) x order by x);
  v_from := coalesce((u.detail->>(p_field || '_at'))::integer, 0); v_at := v_from; v_end := least(cardinality(v_ids), coalesce(p_upto, cardinality(v_ids)));
  v_reason := 'Admit now ' || p_field || ' (s2317), unit ' || u.id;
  while v_at < v_end loop
    exit when v_at > v_from and extract(epoch from clock_timestamp() - v_t0) >= v_secs;
    v_at := v_at + 1; r := null; v_msg := null;
    begin
      r := case p_field when 'entry_wording' then security.admit_now_entry_clause_v1(array[v_ids[v_at]], v_reason) when 'description' then security.admit_now_description_v1(array[v_ids[v_at]], v_reason) end;
      v_why := coalesce(r #>> '{rows,0,outcome}', 'NO_ANSWER');
      if v_why = 'WRITE_REFUSED' then v_msg := r #>> '{rows,0,detail}'; end if;
    exception when others then  -- the writer stopped: this course alone is undone
      get stacked diagnostics v_msg = message_text;
      v_why := case when v_msg like '%:CONSUMER_MISMATCH:%' then 'CONSUMER_MISMATCH' else 'WRITE_REFUSED' end; r := null;
    end;
    v_err := coalesce(left(v_msg, 300), v_err);  -- fixed: display width of a refusal message
    if v_why = 'ADMITTED' then
      v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::integer + 1));
      if r #>> '{rows,0,receipt_id}' is not null then v_receipts := v_receipts || to_jsonb((r #>> '{rows,0,receipt_id}')::bigint); end if;
    elsif v_why = 'ENTRY_ALREADY_LIVE' or v_why = 'ALREADY' or v_why = 'FIELD_ALREADY_FILLED' then v := jsonb_set(v, '{unchanged}', to_jsonb((v->>'unchanged')::integer + 1));
    elsif v_why = 'WRITE_REFUSED' then v := jsonb_set(v, '{failed}', to_jsonb((v->>'failed')::integer + 1));
    else v := security.admit_now_hold_v1(v, v_why); end if;
    v_out := v_out || jsonb_build_object(v_ids[v_at]::text, v_why);
  end loop;
  v := jsonb_set(v, '{read}', to_jsonb(v_at - v_from));
  return jsonb_build_object('state', case when v_at < cardinality(v_ids) then 'more' else 'done' end, 'counts', v, 'receipts', jsonb_array_length(v_receipts), 'receipt_ids', v_receipts, 'examined', v_at - v_from,
                            'detail', jsonb_build_object(p_field || '_at', v_at, p_field || '_outcomes', coalesce(u.detail->(p_field || '_outcomes'), '{}'::jsonb) || v_out))
         || case when v_err is not null then jsonb_build_object('error', v_err) else '{}'::jsonb end;
end $function$;
comment on function security.admit_now_named_step_v1(uuid, text, integer) is 'CF-247 s2317: one step of an Admit now field whose writer takes named courses (entry_wording, description): each course by itself, counted as filled, unchanged, failed or held by the writer''s own reason; service only.';

-- (2) entry wording: the signed readings first
create function security.admit_now_entry_wording_v1(p_unit uuid)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2317: the next courses of the unit; the ones without a signed reading are asked for once by name, waited for, and then every course goes through the writer
declare
  u pipeline.admit_now_units; v_ids uuid[]; v_from integer; v_to integer; v_ask jsonb; v_need uuid[]; v_due integer; v_req bigint; v_answer record; v_body jsonb; v_tries integer;
  v_max integer := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::integer); v_checks integer := greatest(1, security.pipeline_num_v1('admit_now.entry_read_checks', 10)::integer); r jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  if u.id is null then raise exception 'INVALID_INPUT: unknown Admit now unit' using errcode = '22023'; end if;
  v_from := coalesce((u.detail->>'entry_wording_at')::integer, 0); v_to := coalesce((u.detail->>'entry_wording_read_to')::integer, 0); v_ask := u.detail->'entry_wording_reading';
  if coalesce(cardinality(u.course_ids), 0) = 0 or v_to > v_from then return security.admit_now_named_step_v1(u.id, 'entry_wording', case when v_to > v_from then v_to end); end if;
  v_ids := array(select x from (select distinct y x from unnest(u.course_ids) y) z order by x offset v_from limit v_max); v_to := v_from + cardinality(v_ids);
  if v_ask is not null and (v_ask->>'from')::integer = v_from then
    -- asked before: has the reader answered
    select h.status_code, left(h.content, 2000) content, h.error_msg into v_answer from net._http_response h where h.id = (v_ask->>'request')::bigint;  -- fixed: the reader's answer holds counts and reason codes only
    v_tries := coalesce((v_ask->>'checks')::integer, 0) + 1;
    if not found and v_tries < v_checks then return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object('entry_wording_reading', v_ask || jsonb_build_object('checks', v_tries))); end if;
    v_need := array(select x::uuid from jsonb_array_elements_text(v_ask->'courses') x);
    v_body := case when pg_input_is_valid(v_answer.content, 'jsonb') then v_answer.content::jsonb end;
    v_due := (public.svc_untether_op_requests_v2('entry_clause', u.provider_id, 1, v_need)->>'due')::integer;
    v_ask := v_ask || jsonb_build_object('checks', v_tries, 'http', v_answer.status_code, 'left', v_due,
                                         'answer', case when v_body is null then to_jsonb(coalesce(v_answer.error_msg, 'NO_ANSWER')) else jsonb_strip_nulls(jsonb_build_object('error', v_body->'error', 'stored', v_body->'stored', 'refused', v_body->'refused', 'stopped', v_body->'stopped')) end);
    -- the reader stores as many as fit in one call: while the rest gets smaller, it is asked for the rest; a reader that was busy is asked again a few times
    if not (coalesce(v_due, 0) > 0 and (v_due < (v_ask->>'due')::integer or coalesce(v_answer.status_code, 0) = 409 and (v_ask->>'asks')::integer < security.pipeline_num_v1('admit_now.busy_retries', 10))) then v_need := null; end if;  -- fixed: the HTTP code of a busy reader
  else
    v_need := array(select p.course_id from security.admit_now_entry_clause_proofs_v1(v_ids) p where p.reason = 'NO_SIGNED_READING' order by p.course_id);
    v_due := case when cardinality(v_need) > 0 then (public.svc_untether_op_requests_v2('entry_clause', u.provider_id, 1, v_need)->>'due')::integer end;
    if coalesce(v_due, 0) = 0 then v_need := null; end if;
    v_ask := null;
  end if;
  if v_need is not null then
    v_req := pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'ops_read', 'operation', 'entry_clause', 'provider_id', u.provider_id, 'limit', least(v_due, 100), 'subjects', to_jsonb(v_need)));  -- fixed: one call's ceiling
    return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object('entry_wording_reading', jsonb_build_object('from', v_from, 'request', v_req, 'courses', to_jsonb(v_need), 'due', v_due, 'checks', 0, 'asks', coalesce((v_ask->>'asks')::integer, 0) + 1)));
  end if;
  r := security.admit_now_named_step_v1(u.id, 'entry_wording', v_to);
  return jsonb_set(r, '{detail}', (r->'detail') || jsonb_build_object('entry_wording_read_to', v_to) || case when v_ask is not null then jsonb_build_object('entry_wording_reading', v_ask) else '{}'::jsonb end);
end $function$;
comment on function security.admit_now_entry_wording_v1(uuid) is 'CF-247 s2317: one step of the Admit now field entry_wording: asks once for the signed readings its named courses lack, waits for them, then the entry clause writer course by course; service only.';

do $edit$
declare r record; d text; a text;
begin
  -- (3) the due readings of named subjects: the live function with one more condition, under its own name
  d := pg_get_functiondef('public.svc_untether_op_requests_v1(text,uuid,integer)'::regprocedure);
  for r in select * from (values
    (1, 'public.svc_untether_op_requests_v1(p_operation text, p_provider uuid, p_limit integer)', 'public.svc_untether_op_requests_v2(p_operation text, p_provider uuid, p_limit integer, p_subjects uuid[])'),
    (2, $a$     where not exists (select 1 from pipeline.untether_op_answers a where$a$, $b$     where r.intake_id = any (p_subjects)  -- CF-247 s2317: the subjects the caller names (the lists' shared column; for an entry clause the course)
       and not exists (select 1 from pipeline.untether_op_answers a where$b$)) v(n, a, b) order by n loop
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2317: place % of the due readings is not found exactly once', r.n; end if;
    d := replace(d, r.a, r.b);
  end loop;
  execute replace(d, 'CREATE OR REPLACE FUNCTION', 'CREATE FUNCTION');

  -- (1) and (4) the fields, and the course without a stored copy
  for r in select * from (values
    (1, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$'aer', 'english'))) then$a$, $b$'aer', 'english', 'entry_wording', 'description'))) then$b$),
    (2, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$fields are links, fees, intakes, deadline, aer and english'$a$, $b$fields are links, fees, intakes, deadline, aer, english, entry_wording and description'$b$),
    (3, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$'aer', 'english']) with ordinality$a$, $b$'aer', 'english', 'entry_wording', 'description']) with ordinality$b$),
    (4, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$give courses, not universities' using errcode = '22023'; end if;
$a$, $b$give courses, not universities' using errcode = '22023'; end if;
  -- CF-247 s2317: so are entry_wording and description
  if ('entry_wording' = any (v_fields) or 'description' = any (v_fields)) and v_scope <> 'courses' then raise exception 'INVALID_INPUT: entry_wording and description are admitted for named courses; name the courses' using errcode = '22023'; end if;
$b$),
    (5, 'security.admit_now_next_field_v1(uuid)', $a$'aer', 'english'];$a$, $b$'aer', 'english', 'entry_wording', 'description'];$b$),
    (6, 'security.admit_now_field_chunk_v1(uuid)', $a$when 'english' then security.admit_now_english_step_v1(u.id) end;$a$, $b$when 'english' then security.admit_now_english_step_v1(u.id)
                            when 'entry_wording' then security.admit_now_entry_wording_v1(u.id)  -- CF-247 s2317
                            when 'description' then security.admit_now_named_step_v1(u.id, 'description', null) end;$b$),
    (7, 'security.admit_now_entry_clause_proofs_v1(uuid[])', $a$v_reason := case when pg.stands <> 'proven' then pg.reason$a$, $b$v_reason := case when pg.stands is null then 'NO_BOUND_PAGE'  -- CF-247 s2317: a bound page without a stored copy proves nothing
                       when pg.stands <> 'proven' then pg.reason$b$)) v(n, f, a, b) order by n
  loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2317: place % in % is not found exactly once', r.n, r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;
comment on function public.svc_untether_op_requests_v2(text, uuid, integer, uuid[]) is 'CF-247 s2317: the due signed readings of one operation at one university for the subjects named (public.svc_untether_op_requests_v1 with one more condition). Service role only.';

revoke all on function security.admit_now_named_step_v1(uuid, text, integer), security.admit_now_entry_wording_v1(uuid), public.svc_untether_op_requests_v2(text, uuid, integer, uuid[]) from public, anon, authenticated;
grant execute on function public.svc_untether_op_requests_v2(text, uuid, integer, uuid[]) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.admit_now_named_step_v1', 'L4 admit', 'Admission', 'Admit now: one step of a field whose writer takes named courses (entry_wording, description)', 'active', '{}'::text[], 's2317', 'COORD-S1 release 513 section 1'),
  ('function', 'security.admit_now_entry_wording_v1', 'L4 admit', 'Admission', 'Admit now: the entry_wording step; asks once for the signed readings its named courses lack', 'active', '{}'::text[], 's2317', 'COORD-S1 release 513 section 1'),
  ('function', 'public.svc_untether_op_requests_v2', 'L4 admit', 'Admission', 'The due signed readings of named subjects, for the ops_read action', 'active', '{}'::text[], 's2317', 'svc_untether_op_requests_v1 serves the calls that name none')
on conflict do nothing;

do $post$
begin
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and p.proname in ('admit_now_enqueue_v1', 'admit_now_next_field_v1', 'admit_now_field_chunk_v1')
        and p.prosrc like '%''entry_wording''%' and p.prosrc like '%''description''%') <> 3 then raise exception 's2317 read-back: a place is missing'; end if;
  if md5(pg_get_functiondef('public.svc_untether_op_requests_v1(text,uuid,integer)'::regprocedure)) <> 'a8692ca28860f5916c2f245ab25a72ef' then raise exception 's2317 read-back: the unnamed due readings changed'; end if;
  if has_function_privilege('anon', 'public.svc_untether_op_requests_v2(text,uuid,integer,uuid[])', 'execute') or has_function_privilege('authenticated', 'public.svc_untether_op_requests_v2(text,uuid,integer,uuid[])', 'execute') then
    raise exception 's2317 read-back: the due readings are open to a caller without the service role'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2317.cron') then raise exception 's2317 read-back: the active jobs changed'; end if;
end $post$;
