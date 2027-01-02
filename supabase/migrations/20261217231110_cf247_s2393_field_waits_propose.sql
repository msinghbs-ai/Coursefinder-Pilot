-- CF-247 s2393 FieldWaits-ForPass, part 1 of 3 (Platform Admin, 2 January 2027 16:44 and 17:18: way A; DELIVERY-CONTRACT.md section 5, engine test 1; design 2027-01-01/DESIGN-FIELDS-THAT-WAIT-FOR-A-PASS.md;
-- author lane S2-Build). Database only. Generic engine: no university, country, field value, course or page is written here.
--   Some fields can be read and proved by the engine, yet a proved value may still be incomplete (an entry text that stops before its last condition). Nothing in the engine can see that; a reviewer can. So:
--   (1) admit_now.pass_first_fields (a list, empty here) names the fields whose values wait. Empty: every field is written as today, and nothing below runs.
--   (2) pipeline.admit_now_waiting_values: one line for each course (or, from part 3, award), field and value, with the value, its fingerprint (sha256), the page, its copy and the reading. It is a proposal; no feed reads it.
--   (3) security.admit_now_named_step_v1 (entry wording, delivery, campus, each course by itself) asks security.admit_now_pass_gate_v1 before it writes. A proved value without a PASS for exactly this value is proposed and
--       counted as held: WAITS_FOR_PASS; a refused one as HELD_BY_REVIEWER. With a PASS the field's own writer writes it, unchanged, and security.admit_now_pass_done_v1 then reads the live value: another value than the one
--       passed undoes that course alone. Every other answer (no page, no reading, already live, locked) stays the writer's own.
--   (4) a PASS is used once: a value that was written and later taken off waits again. A changed value is a new line; the older line that still waited is closed as replaced.
--   Part 2 gives the reviewer's answer its route; until then nobody can pass a line, so a field named in the list is only proposed. Part 3 brings awards.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job. No temporary objects. Nothing is admitted by this file. Spend: none.
-- Replaces: security.admit_now_named_step_v1 (as s2368 leaves it, md5 checked), whole: two lines more, the rest word for word
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2393-field-waits-propose-contract.spec.mjs; rolled-back database test supabase/tests/s2393_field_waits_propose.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(pg_get_functiondef('security.admit_now_named_step_v1(uuid,text,integer)'::regprocedure)) <> '7e05b139ca575016a9fd73e10e0dff26' then raise exception 's2393 pre-flight: security.admit_now_named_step_v1 is not the version this file stands on'; end if;
  if to_regclass('pipeline.admit_now_waiting_values') is not null then raise exception 's2393 pre-flight: the table already exists'; end if;
  perform set_config('s2393.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
values ('pipeline', 'admit_now.pass_first_fields', 'Admit now: fields that wait for a PASS',
        'Fields whose proved values are proposed and not written until a reviewer has passed exactly that value: entry_wording, delivery, campus. Empty: each proved value is written at once.',
        'list', '[]'::jsonb, null, null, 'fields', 902, 'CF-247 s2393 FieldWaits-ForPass: ships empty', 'Admit now', 'security.admit_now_pass_gate_v1 (s2393)', now())
on conflict (toolset_key, key) do nothing;

create table pipeline.admit_now_waiting_values (
  id bigint generated always as identity primary key,
  provider_id uuid not null references catalogue.providers(id),
  course_id uuid references catalogue.courses(id),
  award_id uuid references scholarship.scholarships(id),  -- for part 3; a line is about one course or one award
  field text not null,
  value jsonb not null,
  fingerprint text not null check (fingerprint ~ '^[0-9a-f]{64}$'),
  evidence_id uuid, evidence_sha256 text, url text, quote text, reader_job_id uuid,
  state text not null default 'waiting' check (state in ('waiting', 'passed', 'held', 'written', 'replaced')),
  proposed_by text not null, first_seen_at timestamptz not null default now(), last_seen_at timestamptz not null default now(),
  decided_by text, decided_at timestamptz, decision_reason text,
  receipt_id bigint, written_at timestamptz,
  check (num_nonnulls(course_id, award_id) = 1),
  unique (course_id, field, fingerprint),
  unique (award_id, field, fingerprint));
create index admit_now_waiting_values_open_idx on pipeline.admit_now_waiting_values (provider_id, field) where state = 'waiting';
alter table pipeline.admit_now_waiting_values enable row level security;
revoke all on pipeline.admit_now_waiting_values from public, anon, authenticated;
comment on table pipeline.admit_now_waiting_values is 'CF-247 s2393: proved values of the fields in admit_now.pass_first_fields, each proposed with its fingerprint and proof, written only after a reviewer has passed exactly that value. Read by the service only; no feed reads it.';

create function security.admit_now_value_proved_v1(p_field text, p_course uuid)
returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2393: what the field's own proof says for one course, and, when it is proved, the whole value a writer would write with its fingerprint. Reads only
declare r record; v jsonb; v_text text;
begin
  if p_field = 'entry_wording' then
    select p.*, e.content_hash sha into r from security.admit_now_entry_clause_proofs_v1(array[p_course]) p left join pipeline.evidence_artifacts e on e.id = p.evidence_id;
    if r.reason = 'ROW_VERIFIED' then  -- the page's second conditions are part of the value: a reviewer sees them too
      v := jsonb_build_object('text', r.clause, 'second', coalesce(security.entry_second_outcome_v1(r.provider_id, r.course_id, r.evidence_id, r.start_at, r.clause_length)->'rows', '[]'::jsonb)); v_text := r.clause; end if;
  elsif p_field = 'delivery' then
    select p.*, p.sha256 sha into r from security.admit_now_delivery_proofs_v1(array[p_course]) p;
    if r.reason = 'ROW_VERIFIED' then v := jsonb_build_object('delivery_mode', r.delivery_mode); v_text := r.quote; end if;
  elsif p_field = 'campus' then
    select p.*, p.sha256 sha into r from security.admit_now_campus_proofs_v1(array[p_course]) p;
    if r.reason = 'ROW_VERIFIED' then v := jsonb_build_object('campus_ids', (select jsonb_agg(x order by x) from unnest(r.campus_ids) x), 'printed', (select jsonb_agg(x order by x) from unnest(r.printed) x)); v_text := r.quote; end if;
  else return jsonb_build_object('reason', 'FIELD_CANNOT_WAIT'); end if;
  return jsonb_build_object('reason', r.reason) || case when v is null then '{}'::jsonb else jsonb_build_object('value', v, 'fingerprint', encode(sha256(convert_to(v::text, 'UTF8')), 'hex'),
    'provider_id', r.provider_id, 'evidence_id', r.evidence_id, 'sha256', r.sha, 'url', r.url, 'job_id', r.job_id, 'quote', v_text) end;
end $function$;

create function security.admit_now_pass_gate_v1(p_field text, p_course uuid, p_lane text)
returns text
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2393: null: the field's writer goes on. Otherwise the reason this course's proved value is not written in this run
declare a jsonb; w pipeline.admit_now_waiting_values;
begin
  if not p_field = any (security.pipeline_list_v1('admit_now.pass_first_fields', '[]'::jsonb)) then return null; end if;
  a := security.admit_now_value_proved_v1(p_field, p_course);
  if a->>'reason' = 'FIELD_CANNOT_WAIT' then return 'FIELD_CANNOT_WAIT'; end if;  -- named in the list, and no proposal is known for it: closed, never written unseen
  if a->'value' is null then return null; end if;  -- nothing proved: the writer writes nothing and names its own reason
  insert into pipeline.admit_now_waiting_values as t (provider_id, course_id, field, value, fingerprint, evidence_id, evidence_sha256, url, quote, reader_job_id, proposed_by)
  values ((a->>'provider_id')::uuid, p_course, p_field, a->'value', a->>'fingerprint', (a->>'evidence_id')::uuid, a->>'sha256', a->>'url', a->>'quote', (a->>'job_id')::uuid, coalesce(nullif(btrim(p_lane), ''), 'admit now'))
  on conflict (course_id, field, fingerprint) do update set last_seen_at = now(),
     -- written once and no longer live, or replaced and now printed again: a new answer is needed, on the copy it stands on today
     state = case when t.state in ('written', 'replaced') then 'waiting' else t.state end,
     decided_by = case when t.state in ('written', 'replaced') then null else t.decided_by end, decided_at = case when t.state in ('written', 'replaced') then null else t.decided_at end,
     decision_reason = case when t.state in ('written', 'replaced') then null else t.decision_reason end,
     evidence_id = excluded.evidence_id, evidence_sha256 = excluded.evidence_sha256, url = excluded.url, quote = excluded.quote, reader_job_id = excluded.reader_job_id
  returning * into w;
  update pipeline.admit_now_waiting_values t set state = 'replaced', last_seen_at = now() where t.course_id = p_course and t.field = p_field and t.state = 'waiting' and t.id <> w.id;
  return case w.state when 'passed' then null when 'held' then 'HELD_BY_REVIEWER' else 'WAITS_FOR_PASS' end;
end $function$;

create function security.admit_now_pass_done_v1(p_field text, p_course uuid, p_receipt bigint)
returns void
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2393: after the field's writer: the live value is the one that was passed, or this course is undone. The PASS is then used
declare w pipeline.admit_now_waiting_values; v_same boolean;
begin
  if not p_field = any (security.pipeline_list_v1('admit_now.pass_first_fields', '[]'::jsonb)) then return; end if;
  for w in select * from pipeline.admit_now_waiting_values t where t.course_id = p_course and t.field = p_field and t.state = 'passed' loop
    v_same := case p_field
      when 'entry_wording' then exists (select 1 from catalogue.course_entry_requirements q where q.course_id = p_course and q.status = 'active' and q.description = w.value->>'text')
      when 'delivery' then exists (select 1 from catalogue.courses c where c.id = p_course and c.delivery_mode = w.value->>'delivery_mode')
      when 'campus' then (select jsonb_agg(cc.campus_id order by cc.campus_id) from catalogue.course_campuses cc where cc.course_id = p_course) = w.value->'campus_ids' end;
    if v_same then
      update pipeline.admit_now_waiting_values t set state = 'written', receipt_id = p_receipt, written_at = now() where t.id = w.id;
      return;
    end if;
  end loop;
  raise exception 'WRITTEN_WITHOUT_ITS_PASS: % of course % is not the value that was passed; nothing was kept', p_field, p_course;
end $function$;

create or replace function security.admit_now_named_step_v1(p_unit uuid, p_field text, p_upto integer)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2319: the next named courses of the unit, each by itself through the field's own writer; p_upto: go no further than this course (null: the unit's last)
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
  v_reason := 'Admit now ' || p_field || ' (s2319), unit ' || u.id;
  while v_at < v_end loop
    exit when v_at > v_from and extract(epoch from clock_timestamp() - v_t0) >= v_secs;
    v_at := v_at + 1; r := null; v_msg := null;
    begin
      v_why := security.admit_now_pass_gate_v1(p_field, v_ids[v_at], u.lane);  -- CF-247 s2393: null unless the field waits for a PASS and this value has none
      if v_why is null then
      r := case p_field when 'entry_wording' then security.admit_now_entry_clause_v1(array[v_ids[v_at]], v_reason) when 'description' then security.admit_now_description_v1(array[v_ids[v_at]], v_reason)
                        when 'delivery' then security.admit_now_delivery_v1(array[v_ids[v_at]], v_reason)
                        when 'campus' then security.admit_now_campus_v1(array[v_ids[v_at]], v_reason) end;  -- CF-247 s2367
      v_why := coalesce(r #>> '{rows,0,outcome}', 'NO_ANSWER');
      if v_why = 'ADMITTED' then perform security.admit_now_pass_done_v1(p_field, v_ids[v_at], (r #>> '{rows,0,receipt_id}')::bigint); end if;  -- CF-247 s2393
      end if;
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

comment on function security.admit_now_value_proved_v1(text, uuid) is 'CF-247 s2393: for one course and a field that can wait for a PASS, the proof''s answer and, when proved, the whole value with its fingerprint. Reads only.';
comment on function security.admit_now_pass_gate_v1(text, uuid, text) is 'CF-247 s2393: whether a proved value may be written now: null, or WAITS_FOR_PASS / HELD_BY_REVIEWER / FIELD_CANNOT_WAIT. Proposes the value when it waits. Does nothing for a field that is not in admit_now.pass_first_fields.';
comment on function security.admit_now_pass_done_v1(text, uuid, bigint) is 'CF-247 s2393: after a write of a field that waits for a PASS: the live value is the passed one and the PASS is used, or the write is undone.';
revoke all on function security.admit_now_value_proved_v1(text, uuid), security.admit_now_pass_gate_v1(text, uuid, text), security.admit_now_pass_done_v1(text, uuid, bigint), security.admit_now_named_step_v1(uuid, text, integer) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.admit_now_waiting_values', 'L4 admit', 'Admission', 'Proved values that wait for a reviewer''s PASS, one line for each course, field and value', 'active', '{}'::text[], 's2393', 'DELIVERY-CONTRACT.md section 5, test 1'),
  ('function', 'security.admit_now_value_proved_v1', 'L4 admit', 'Admission', 'The whole proved value of a field that can wait for a PASS, with its fingerprint', 'active', '{}'::text[], 's2393', 'DELIVERY-CONTRACT.md section 5, test 1'),
  ('function', 'security.admit_now_pass_gate_v1', 'L4 admit', 'Admission', 'Holds a proved value back until exactly that value has a PASS', 'active', '{}'::text[], 's2393', 'DELIVERY-CONTRACT.md section 5, test 1'),
  ('function', 'security.admit_now_pass_done_v1', 'L4 admit', 'Admission', 'Checks that the written value is the passed one and uses the PASS', 'active', '{}'::text[], 's2393', 'DELIVERY-CONTRACT.md section 5, test 1')
on conflict do nothing;

do $post$
declare f text;
begin
  if (select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'admit_now.pass_first_fields') is distinct from '[]'::jsonb then raise exception 's2393 read-back: the list is not empty'; end if;
  foreach f in array string_to_array('security.admit_now_value_proved_v1(text,uuid) security.admit_now_pass_gate_v1(text,uuid,text) security.admit_now_pass_done_v1(text,uuid,bigint) security.admit_now_named_step_v1(uuid,text,integer)', ' ') loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then raise exception 's2393 read-back: % is open to a signed-in caller', f; end if; end loop;
  if has_table_privilege('authenticated', 'pipeline.admit_now_waiting_values', 'select') or has_table_privilege('anon', 'pipeline.admit_now_waiting_values', 'select') then raise exception 's2393 read-back: the table is open'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2393.cron') then raise exception 's2393 read-back: the active jobs changed'; end if;
end $post$;
