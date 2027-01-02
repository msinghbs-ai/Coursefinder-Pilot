-- CF-247 s2395 FieldWaits-ForPass, part 3 of 3: scholarships (Platform Admin, 2 January 2027 16:44 and 17:18: way A; DELIVERY-CONTRACT.md section 5, engine test 1; author lane S2-Build). Database only. Stands on s2393, s2394.
-- Generic engine: no university, country, award or value is written here.
--   Scholarships have a call of their own (s2381) and are not a field of the one call. This part makes them one, and lets them wait for a PASS like the other fields:
--   (1) "scholarships" is a field of Admit now for named universities. Its step asks the existing call for the pages that are due, waits for the reader, then asks it to publish what passes every publishing check.
--   (2) with scholarships in admit_now.pass_first_fields an award that may be published is proposed first: name, value, tiers, dates, audience, nationalities, conditions, page and its courses (how many, and a fingerprint of which), as one value with its fingerprint.
--       It is published only after a PASS for exactly these facts; a changed fact is a new line. Both routes that publish by themselves ask the same question: the on-demand call and security.scholarship_auto_publish_v1 (its job is off).
--   (3) the reviewer's list and answers of s2394 take awards as they take courses.
--   (4) the swap of a live entry text whose page has changed (s2321) asks the same gate (S2-Acceptance, 2 January 2027 17:49): the new text is proposed, the old one stays live until exactly the new one has its PASS.
--       The proof of a new text needs the old one set aside, so the swap hands its own proof to the gate: security.admit_now_pass_ask_v1 is the gate's second half, unchanged, and both routes use it.
--   Empty list: everything publishes as today. An award that is live is never taken off here. Discovery of new pages and the paid extraction stay outside this call, as in s2381.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job. No temporary objects. Nothing is published by this file. Spend: none by this file.
-- Replaces: public.svc_scholarships_admit_now_v1, security.scholarship_auto_publish_v1, security.admit_now_enqueue_v1, security.admit_now_next_field_v1, security.admit_now_field_chunk_v1, public.svc_admit_now_waiting_v1,
--           public.svc_admit_now_pass_v1, public.svc_admit_now_university_v1, security.admit_now_entry_replace_v1, security.admit_now_pass_gate_v1, each by exact replacements found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2395-field-waits-scholarships-contract.spec.mjs; rolled-back database test supabase/tests/s2395_field_waits_scholarships.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if to_regprocedure('public.svc_admit_now_pass_v1(text,jsonb)') is null then raise exception 's2395 pre-flight: s2394 goes first'; end if;
  if to_regprocedure('security.admit_now_scholarships_v1(uuid)') is not null then raise exception 's2395 pre-flight: the step already exists'; end if;
  perform set_config('s2395.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

create function security.admit_now_pass_ask_v1(p_field text, p_course uuid, p_lane text, p_proved jsonb)
returns text
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2395: the second half of the gate (s2393), word for word: this proved value has its PASS (null), or it is proposed and the reason it waits comes back
declare a jsonb := p_proved; w pipeline.admit_now_waiting_values;
begin
  if not p_field = any (security.pipeline_list_v1('admit_now.pass_first_fields', '[]'::jsonb)) then return null; end if;
  if a->'value' is null then raise exception 'NO_PROVED_VALUE: % of course % has no proof to ask a PASS for', p_field, p_course; end if;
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

create function security.admit_now_awards_go_v1(p_awards uuid[], p_lane text, p_propose boolean)
returns uuid[]
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2395: of the awards that may be published, those that may be published now. All of them, unless scholarships wait for a PASS
declare s record; v jsonb; v_print text; w pipeline.admit_now_waiting_values; v_go uuid[] := '{}';
begin
  if not 'scholarships' = any (security.pipeline_list_v1('admit_now.pass_first_fields', '[]'::jsonb)) then return p_awards; end if;
  for s in select x.*, e.content_hash sha from scholarship.scholarships x left join pipeline.evidence_artifacts e on e.id = x.evidence_id where x.id = any (p_awards) order by x.id loop
    v := jsonb_build_object('name', s.name, 'description', s.description, 'kind', s.scholarship_type, 'audience', s.audience, 'year', s.academic_year, 'study_start', s.study_start_label, 'study_start_date', s.study_start_date, 'application', s.application_required, 'type', s.award_value_type, 'amount', s.award_amount, 'percentage', s.award_percentage, 'currency', s.award_currency_code, 'maximum', s.award_value_is_maximum,
           'fee_type', s.award_applies_to_fee_type, 'fee_basis', s.award_fee_basis, 'duration', s.award_duration_basis, 'text', s.award_value_text, 'opens', s.application_open_date, 'closes', s.application_close_date, 'opens_precision', s.application_open_precision, 'closes_precision', s.application_close_precision, 'url', s.source_url,
           'nationalities', (select jsonb_agg(n order by n) from unnest(s.nationalities) n),
           'tiers', (select jsonb_agg(jsonb_build_object('label', t.label, 'amount', t.amount, 'percentage', t.percentage, 'currency', t.currency_code, 'basis', t.basis, 'maximum', t.maximum_amount, 'notes', t.notes) order by t.display_order, t.tier_code) from scholarship.award_tiers t where t.scholarship_id = s.id),
           'courses', (select count(*) from scholarship.course_mappings m where m.scholarship_id = s.id and m.mapping_state = 'mapped'),
           -- which courses, not only how many: other courses are another value
           'courses_print', (select encode(sha256(convert_to(coalesce(string_agg(distinct m.course_id::text, ',' order by m.course_id::text), ''), 'UTF8')), 'hex') from scholarship.course_mappings m where m.scholarship_id = s.id and m.mapping_state = 'mapped'));
    v_print := encode(sha256(convert_to(v::text, 'UTF8')), 'hex');
    if p_propose then
      insert into pipeline.admit_now_waiting_values as t (provider_id, award_id, field, value, fingerprint, evidence_id, evidence_sha256, url, quote, proposed_by)
      values (s.provider_id, s.id, 'scholarships', v, v_print, s.evidence_id, s.sha, s.source_url, s.award_value_text, coalesce(nullif(btrim(p_lane), ''), 'admit now'))
      on conflict (award_id, field, fingerprint) do update set last_seen_at = now(), evidence_id = excluded.evidence_id, evidence_sha256 = excluded.evidence_sha256,
         state = case when t.state in ('written', 'replaced') then 'waiting' else t.state end, decided_by = case when t.state in ('written', 'replaced') then null else t.decided_by end,
         decided_at = case when t.state in ('written', 'replaced') then null else t.decided_at end, decision_reason = case when t.state in ('written', 'replaced') then null else t.decision_reason end
      returning * into w;
      update pipeline.admit_now_waiting_values t set state = 'replaced', last_seen_at = now() where t.award_id = s.id and t.field = 'scholarships' and t.state = 'waiting' and t.id <> w.id;
    else
      w := null; select * into w from pipeline.admit_now_waiting_values t where t.award_id = s.id and t.field = 'scholarships' and t.fingerprint = v_print;
    end if;
    if w.state = 'passed' then v_go := v_go || s.id; end if;
  end loop;
  return v_go;
end $function$;

create function security.admit_now_awards_done_v1(p_awards uuid[])
returns void
language sql security definer set search_path to ''
as $function$
  -- CF-247 s2395: the PASS of a published award is used; published again later, it needs a new one
  update pipeline.admit_now_waiting_values t set state = 'written', written_at = now(),
         receipt_id = (select e.id from pipeline.admin_control_events e where e.action = 'scholarship_admit_now_publish' and e.target = t.award_id::text and e.created_at >= now() order by e.id desc limit 1)
    from scholarship.scholarships s where s.id = t.award_id and s.publication_status = 'published' and t.award_id = any (p_awards) and t.field = 'scholarships' and t.state = 'passed'
$function$;

create function security.admit_now_scholarships_v1(p_unit uuid)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2395: the scholarships of the unit's university through the existing on-demand call: read what is due, wait, publish what may be published
declare
  u pipeline.admit_now_units; v jsonb := security.admit_now_zero_v1(); r jsonb; k record; v_asked integer; v_due integer; v_tries integer; v_ids jsonb; v_done integer;
  v_checks integer := greatest(1, security.pipeline_num_v1('admit_now.field_read_checks', 15)::integer);
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  if u.id is null then raise exception 'INVALID_INPUT: unknown Admit now unit' using errcode = '22023'; end if;
  if not exists (select 1 from pipeline.ondemand_api_actors x where x.lane = lower(btrim(coalesce(u.lane, ''))) and x.enabled) then return jsonb_build_object('state', 'done', 'counts', security.admit_now_hold_v1(v, 'NOT_AN_ON_DEMAND_LANE'), 'examined', 0); end if;
  if security.provider_sch_search_off_v1(u.provider_id) then return jsonb_build_object('state', 'done', 'counts', security.admit_now_hold_v1(v, 'SCHOLARSHIPS_SWITCHED_OFF'), 'examined', 0); end if;
  if exists (select 1 from security.provider_hidden_v1 h where h.provider_id = u.provider_id) then return jsonb_build_object('state', 'done', 'counts', security.admit_now_hold_v1(v, 'PROVIDER_NOT_LIVE'), 'examined', 0); end if;
  v_tries := coalesce((u.detail->>'scholarships_checks')::integer, 0) + 1;
  if v_tries < v_checks then
    r := public.svc_scholarships_admit_now_v1(u.lane, u.provider_id, 'read', true); v_asked := (r #>> '{read,asked}')::integer; v_due := (r #>> '{read,due}')::integer;
    if v_asked = 0 and v_due > 0 then r := public.svc_scholarships_admit_now_v1(u.lane, u.provider_id, 'read', false); v_asked := (r->>'done')::integer; end if;
    if v_asked > 0 then return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object('scholarships_checks', v_tries, 'scholarships_asked', v_asked, 'scholarships_left', v_due)); end if;
  end if;
  r := public.svc_scholarships_admit_now_v1(u.lane, u.provider_id, 'publish', false); v_done := (r->>'done')::integer;
  select coalesce(jsonb_agg(e.id order by e.id), '[]'::jsonb) into v_ids from pipeline.admin_control_events e
   where v_done > 0 and e.action = 'scholarship_admit_now_publish' and e.created_at >= now() and e.detail->>'provider_id' = u.provider_id::text;
  v := jsonb_set(v, '{filled}', to_jsonb(v_done));
  v := jsonb_set(v, '{unchanged}', to_jsonb((select count(*) from scholarship.scholarships s where s.provider_id = u.provider_id and s.lifecycle_status = 'active' and s.publication_status = 'published') - v_done));
  for k in select j.key, j.value::integer n from jsonb_each_text(coalesce(r #> '{publish,not_yet_because}', '{}'::jsonb)) j loop v := security.admit_now_hold_v1(v, k.key, k.n); end loop;
  if (r #>> '{publish,automatic_publishing}')::boolean is not true and (r #>> '{publish,may_be_published}')::integer > 0 then v := security.admit_now_hold_v1(v, 'AUTOMATIC_PUBLISHING_OFF', (r #>> '{publish,may_be_published}')::integer); end if;
  return jsonb_build_object('state', 'done', 'counts', v, 'receipts', jsonb_array_length(v_ids), 'receipt_ids', v_ids, 'examined', v_done, 'detail', jsonb_build_object('scholarships_checks', v_tries, 'scholarships_report', r));
end $function$;

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    (1, 'public.svc_scholarships_admit_now_v1(text,uuid,text,boolean)', $a$        v_new int;
begin$a$, $b$        v_new int; v_all uuid[];  -- CF-247 s2395
begin$b$),
    (2, 'public.svc_scholarships_admit_now_v1(text,uuid,text,boolean)', $a$  v_on := security.scholarship_setting('auto_publish', 0) >= 1;
$a$, $b$  v_on := security.scholarship_setting('auto_publish', 0) >= 1;
  -- CF-247 s2395: with scholarships in admit_now.pass_first_fields only what has its PASS; the rest is proposed and waits
  v_all := v_ok; v_ok := security.admit_now_awards_go_v1(v_all, v_lane, not p_preview and p_step = 'publish');
  if cardinality(v_all) > cardinality(v_ok) then v_why := v_why || jsonb_build_object('WAITS_FOR_PASS', cardinality(v_all) - cardinality(v_ok)); end if;
$b$),
    (3, 'public.svc_scholarships_admit_now_v1(text,uuid,text,boolean)', $a$    v_done := cardinality(v_ok);
  end if;$a$, $b$    v_done := cardinality(v_ok);
    perform security.admit_now_awards_done_v1(v_ok);  -- CF-247 s2395
  end if;$b$),
    (4, 'security.scholarship_auto_publish_v1()', $a$  v_ref := to_char(now() at time zone 'Australia/Melbourne', 'DD Mon YYYY HH24:MI');
$a$, $b$  v_ref := to_char(now() at time zone 'Australia/Melbourne', 'DD Mon YYYY HH24:MI');
  v_ids := security.admit_now_awards_go_v1(v_ids, 'auto-publish', true);  -- CF-247 s2395: an award that waits for a PASS is not published by itself
$b$),
    (5, 'security.scholarship_auto_publish_v1()', $a$values ('publish', 'auto-publish ' || v_ref, v_ids);
$a$, $b$values ('publish', 'auto-publish ' || v_ref, v_ids);
    perform security.admit_now_awards_done_v1(v_ids);  -- CF-247 s2395
$b$),
    (6, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$'campus', 'university'))) then$a$, $b$'campus', 'university', 'scholarships'))) then$b$),
    (7, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$delivery, campus and university'$a$, $b$delivery, campus, university and scholarships'$b$),
    (8, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$'campus', 'university']) with ordinality$a$, $b$'campus', 'university', 'scholarships']) with ordinality$b$),
    (9, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$is asked for named universities' using errcode = '22023'; end if;
$a$, $b$is asked for named universities' using errcode = '22023'; end if;
  -- CF-247 s2395: scholarships belong to a university: named universities, never all at once, never single courses
  if 'scholarships' = any (v_fields) and (v_scope <> 'universities' or jsonb_typeof(v_list) = 'string') then raise exception 'INVALID_INPUT: scholarships are asked for named universities' using errcode = '22023'; end if;
$b$),
    (10, 'security.admit_now_next_field_v1(uuid)', $a$'campus', 'university'];$a$, $b$'campus', 'university', 'scholarships'];$b$),
    (11, 'security.admit_now_field_chunk_v1(uuid)', $a$when 'university' then security.admit_now_university_v1(u.id) end;$a$, $b$when 'university' then security.admit_now_university_v1(u.id)
                            when 'scholarships' then security.admit_now_scholarships_v1(u.id) end;$b$),
    (12, 'public.svc_admit_now_waiting_v1(uuid,text,text,bigint,integer)', $a$'course', coalesce(nullif(c.display_title, ''), c.canonical_title),$a$, $b$'course', coalesce(nullif(c.display_title, ''), c.canonical_title), 'award_id', w.award_id,$b$),
    (13, 'public.svc_admit_now_waiting_v1(uuid,text,text,bigint,integer)', $a$ join catalogue.courses c on c.id = w.course_id$a$, $b$ left join catalogue.courses c on c.id = w.course_id$b$),
    (14, 'public.svc_admit_now_pass_v1(text,jsonb)', $a$'course_id', w.course_id, 'field'$a$, $b$'course_id', w.course_id, 'award_id', w.award_id, 'field'$b$),
    (15, 'public.svc_admit_now_university_v1(text,uuid,boolean)', $a$    if exists (select 1 from pipeline.mapping_module_state s where s.module = f)
$a$, $b$    if f <> 'scholarships'  -- CF-247 s2395: read by the scholarship reader at every university; a reading rule of its own is an extra, not a condition
       and exists (select 1 from pipeline.mapping_module_state s where s.module = f)
$b$),
    (16, 'security.admit_now_pass_gate_v1(text,uuid,text)', $a$  insert into pipeline.admit_now_waiting_values as t (provider_id, course_id, field, value, fingerprint, evidence_id, evidence_sha256, url, quote, reader_job_id, proposed_by)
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
$a$, $b$  return security.admit_now_pass_ask_v1(p_field, p_course, p_lane, a);  -- CF-247 s2395
$b$),
    (17, 'security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[])', $a$v_due integer; v_second jsonb;$a$, $b$v_due integer; v_second jsonb; v_proved jsonb;  -- CF-247 s2395$b$),
    (18, 'security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[])', $a$select to_jsonb(p) into v_new from security.admit_now_entry_clause_proofs_v1(array[v_course]) p limit 1; end if;$a$,
         $b$select to_jsonb(p) into v_new from security.admit_now_entry_clause_proofs_v1(array[v_course]) p limit 1; end if;
          -- CF-247 s2395: where the field waits for a PASS, the new text as the gate compares it, proved while the old one is set aside
          v_proved := case when v_new->>'reason' = 'ROW_VERIFIED' and 'entry_wording' = any (security.pipeline_list_v1('admit_now.pass_first_fields', '[]'::jsonb)) then security.admit_now_value_proved_v1('entry_wording', v_course) end;$b$),
    (19, 'security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[])', $a$      if v_why is null and p_preview then v_why := 'WOULD_REPLACE'; end if;
$a$, $b$      if v_why is null and p_preview then v_why := 'WOULD_REPLACE'; end if;
      if v_why is null then v_why := security.admit_now_pass_ask_v1('entry_wording', v_course, 'admit now replace', v_proved); end if;  -- CF-247 s2395: without its PASS the old text stays live
$b$),
    (20, 'security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[])', $a$        v_receipts := jsonb_build_object('old_out',$a$, $b$        perform security.admit_now_pass_done_v1('entry_wording', v_course, (v_in #>> '{rows,0,receipt_id}')::bigint);  -- CF-247 s2395
        v_receipts := jsonb_build_object('old_out',$b$)) v(n, f, a, b) order by n
  loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2395: place % in % is not found exactly once', r.n, r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

comment on function security.admit_now_pass_ask_v1(text, uuid, text, jsonb) is 'CF-247 s2395: the second half of the gate: whether a value the caller has proved has its PASS; proposes it when it has none. Used by the gate and by the swap of a live entry text.';
comment on function security.admit_now_awards_go_v1(uuid[], text, boolean) is 'CF-247 s2395: of the awards that pass the publishing checks, those that may be published now: all, or, when scholarships wait for a PASS, those whose present facts have one; the others are proposed.';
comment on function security.admit_now_awards_done_v1(uuid[]) is 'CF-247 s2395: marks the PASS of the published awards as used.';
comment on function security.admit_now_scholarships_v1(uuid) is 'CF-247 s2395: Admit now''s step for a university''s scholarships: reads the due pages, waits, publishes through the existing on-demand call.';
revoke all on function security.admit_now_pass_ask_v1(text, uuid, text, jsonb), security.admit_now_awards_go_v1(uuid[], text, boolean), security.admit_now_awards_done_v1(uuid[]), security.admit_now_scholarships_v1(uuid) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.admit_now_pass_ask_v1', 'L4 admit', 'Admission', 'The gate''s second half: a value already proved, with or without its PASS', 'active', '{}'::text[], 's2395', 'DELIVERY-CONTRACT.md section 5, test 1'),
  ('function', 'security.admit_now_awards_go_v1', 'L4 admit', 'Scholarships', 'Holds an award back until its present facts have a PASS', 'active', '{}'::text[], 's2395', 'DELIVERY-CONTRACT.md section 5, test 1'),
  ('function', 'security.admit_now_awards_done_v1', 'L4 admit', 'Scholarships', 'Marks the PASS of a published award as used', 'active', '{}'::text[], 's2395', 'DELIVERY-CONTRACT.md section 5, test 1'),
  ('function', 'security.admit_now_scholarships_v1', 'L4 admit', 'Scholarships', 'Admit now: a university''s scholarships as one field of the one call', 'active', '{}'::text[], 's2395', 'DELIVERY-CONTRACT.md section 5, test 1')
on conflict do nothing;

do $post$
declare f text;
begin
  foreach f in array string_to_array('security.admit_now_pass_ask_v1(text,uuid,text,jsonb) security.admit_now_pass_gate_v1(text,uuid,text) security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[]) security.admit_now_awards_go_v1(uuid[],text,boolean) security.admit_now_awards_done_v1(uuid[]) security.admit_now_scholarships_v1(uuid) public.svc_scholarships_admit_now_v1(text,uuid,text,boolean) public.svc_admit_now_pass_v1(text,jsonb) public.svc_admit_now_waiting_v1(uuid,text,text,bigint,integer)', ' ') loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then raise exception 's2395 read-back: % is open to a signed-in caller', f; end if; end loop;
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and p.proname in ('admit_now_enqueue_v1', 'admit_now_next_field_v1', 'admit_now_field_chunk_v1') and p.prosrc like '%''scholarships''%') <> 3 then raise exception 's2395 read-back: a place is missing'; end if;
  if 'scholarships' = any (security.pipeline_list_v1('admit_now.pass_first_fields', '[]'::jsonb) || security.pipeline_list_v1('admit_now.university_fields', '[]'::jsonb)) then raise exception 's2395 read-back: the field is already in a list'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2395.cron') then raise exception 's2395 read-back: the active jobs changed'; end if;
end $post$;
