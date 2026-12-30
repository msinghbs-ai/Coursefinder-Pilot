-- Guards: CF-247 s2326 Cycle-UpdateAllFields steps 4 and 5 (UPDATE-CYCLE-V743.md section 7). Run after s2321, s2325 and its own migration, then rolled back.
-- Universities, courses and awards are picked at run time. Older values are made inside the test from the live ones. The container is not called: a unit whose reading needs it is not run here; its
-- comparison is proved on a real reading cycle that ended.
--   (A) off: nothing starts; no caller without the service role;
--   (B) entry wording at one university: an unchanged course SAME, a changed one CHANGED with two receipts (line 5), one line refused by name, a busy university refused; every due line one outcome;
--   (C) line 8: a new clause that a feed does not show: HELD, and the old one live byte for byte;
--   English (D) is s2326_cycle_read_and_compare_english.sql, apart because its proofs take over a minute;
--   (E) awards: a closed one off (line 6), an open one SAME; line 7: the same lines again write nothing;
--   (F) fees, starts and links on a real ended reading cycle: SAME, CHANGED (line 2), FIRST and NEW_YEAR (line 3), HELD with the writer's reason; the changes are made in the test, not by the
--       writers;
--   (H) each held course keeps a reason of its own: links and starts one course at a time, closing dates from the writer's own rows.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; r jsonb; x record; f text; v_p uuid; v_ids uuid[]; v_c uuid; v_row uuid; v_copy uuid; v_doc uuid; v_run uuid; v_ev bigint; v_was jsonb; v_def text; v_none uuid; v_open uuid; v_closed uuid; u pipeline.admit_now_units; v_due jsonb; v_id bigint; v_b jsonb; v_k uuid[];
begin
  -- (A)
  foreach f in array string_to_array('security.cycle_update_start_v1(uuid,jsonb,uuid,text) security.cycle_compare_v1(uuid) security.cycle_replace_step_v1(uuid)', ' ') loop
    if has_function_privilege('authenticated', f, 'execute') then raise exception '(A) % is open', f; end if; end loop;
  begin perform security.cycle_update_start_v1((select id from catalogue.providers limit 1), '[]'::jsonb, null, 'rolled-back test s2326'); raise exception '(A) it starts while it is off'; exception when sqlstate '22023' then if sqlerrm not like 'OFF:%' then raise; end if; end;
  update pipeline.platform_toolset_settings set value = '1' where toolset_key = 'pipeline' and key = 'cycle.update_on';
  update pipeline.admit_now_units set state = 'done', finished_at = now() where state in ('queued', 'running');  -- test only: rolled back

  -- (B) the university with the most live clauses that are read on today's settings
  select c.provider_id, array_agg(c.id order by c.id) ids into x from catalogue.course_entry_requirements q join catalogue.courses c on c.id = q.course_id and c.lifecycle_status = 'active' where q.status = 'active' and q.provenance->>'contract' = 's2226' group by 1 order by count(*) desc limit 1;
  v_p := x.provider_id;
  v_ids := array(select (z.value->>'course_id')::uuid from jsonb_array_elements(security.admit_now_entry_replace_v1(x.ids[1:6], 'rolled-back test s2326')->'rows') z where z.value->>'outcome' = 'UNCHANGED');
  if cardinality(v_ids) < 3 then raise exception 's2326 setup: % readable clauses', cardinality(v_ids); end if;
  v_ids := v_ids[1:3]; v_c := v_ids[1];
  select q.id, q.evidence_id into v_row, v_copy from catalogue.course_entry_requirements q where q.course_id = v_c and q.status = 'active' and q.provenance->>'contract' = 's2226';
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(a, jsonb_build_object('id', gen_random_uuid(), 'content_hash', repeat('b', 64), 'captured_at', a.captured_at - interval '30 days', 'evidence_group_key', null, 'capture_version', null))).* from pipeline.evidence_artifacts a where a.id = v_copy returning id into v_doc;
  update catalogue.course_entry_requirements q set evidence_id = v_doc, description = 'An older wording of the clause, before the page changed.', quote = 'An older wording of the clause, before the page changed.' where q.id = v_row;
  v_due := (select jsonb_agg(jsonb_build_object('course', c, 'fields', jsonb_build_array('entry_wording'), 'reason', 'TIME_PASSED')) from unnest(v_ids) c) || jsonb_build_object('course', gen_random_uuid(), 'fields', jsonb_build_array('fees'));
  -- (C) first with a feed that shows something else
  select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_entry_requirements q where q.course_id = v_c;
  begin
    v_def := pg_get_functiondef('public.website_v3_course(text)'::regprocedure);
    execute regexp_replace(v_def, 'AS \$function\$.*\$function\$', $z$AS $function$ begin return '{"item":{"entry":{"requirements_note":"something else"}}}'::jsonb; end $function$$z$);
    r := security.cycle_update_start_v1(v_p, v_due, null, 'rolled-back test s2326'); v_run := (r->>'run')::uuid;
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null, courses = cardinality(course_ids) where id = (r #>> '{units,0,unit}')::uuid;
    for i in 1 .. 8 loop perform security.admit_now_chunk_v1((r #>> '{units,0,unit}')::uuid, 50); exit when (select state from pipeline.admit_now_units where id = (r #>> '{units,0,unit}')::uuid) <> 'running'; end loop;
    execute v_def;
    if not exists (select 1 from pipeline.cycle_outcomes o where o.run_id = v_run and o.entity_id = v_c and o.outcome = 'HELD' and o.why = 'CONSUMER_MISMATCH' and o.before = o.after) or (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_entry_requirements q where q.course_id = v_c) is distinct from v_was then
      raise exception '(C) the failed new value: %', (select jsonb_agg(to_jsonb(o)) from pipeline.cycle_outcomes o where o.run_id = v_run); end if;
    raise exception 's2326 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  r := security.cycle_update_start_v1(v_p, v_due, null, 'rolled-back test s2326'); v_run := (r->>'run')::uuid;
  if jsonb_array_length(r->'units') <> 1 or r #>> '{units,0,group}' <> 'entry_wording:replace' or jsonb_array_length(r->'refused') <> 1 or r->>'due' <> '3' then raise exception '(B) the start: %', r; end if;
  if security.cycle_update_start_v1(v_p, v_due, null, 'rolled-back test s2326')->>'why' is distinct from 'BUSY' then raise exception '(B) a busy university was started'; end if;
  update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null, courses = cardinality(course_ids) where id = (r #>> '{units,0,unit}')::uuid;
  for i in 1 .. 8 loop perform security.admit_now_chunk_v1((r #>> '{units,0,unit}')::uuid, 50); exit when (select state from pipeline.admit_now_units where id = (r #>> '{units,0,unit}')::uuid) <> 'running'; end loop;
  select * into u from pipeline.admit_now_units where id = (r #>> '{units,0,unit}')::uuid;
  if u.state <> 'done' or u.counts #>> '{entry_wording,replaced}' <> '1' or u.counts #>> '{entry_wording,unchanged}' <> '2' then raise exception '(B) the unit: % % % %', u.state, u.counts, u.last_error, u.detail; end if;
  if (select count(*) filter (where o.outcome = 'SAME') from pipeline.cycle_outcomes o where o.run_id = v_run) <> 2
     or not exists (select 1 from pipeline.cycle_outcomes o where o.run_id = v_run and o.entity_id = v_c and o.outcome = 'CHANGED' and jsonb_array_length(o.receipts) = 2 and o.before <> o.after) or exists (select 1 from pipeline.cycle_outcomes o where o.run_id = v_run and o.outcome is null) then
    raise exception '(B) the outcomes: %', (select jsonb_agg(jsonb_build_array(o.outcome, o.why, o.receipts)) from pipeline.cycle_outcomes o where o.run_id = v_run); end if;
  v_say := v_say || 'entry wording: 1 CHANGED with 2 receipts, 2 SAME, 1 line refused, busy refused; a failed one HELD with the old live'::text;

  -- (E)
  select s.provider_id, s.id into x from scholarship.scholarships s where s.publication_status = 'published' and s.lifecycle_status = 'active' and security.scholarship_closed_v1(s.application_close_date, s.application_close_precision)
     and exists (select 1 from scholarship.scholarships o where o.provider_id = s.provider_id and o.publication_status = 'published' and o.lifecycle_status = 'active' and o.application_close_date > current_date + 30) and security.scholarship_close_named_v1(array[s.id], 'rolled-back test s2326') #>> '{rows,0,outcome}' = 'WOULD_CLOSE' order by s.id limit 1;
  v_closed := x.id; v_p := x.provider_id; select o.id into v_open from scholarship.scholarships o where o.provider_id = v_p and o.publication_status = 'published' and o.lifecycle_status = 'active' and o.application_close_date > current_date + 30
     and security.scholarship_next_round_v1(array[o.id], 'rolled-back test s2326') #>> '{rows,0,outcome}' = 'UNCHANGED' order by o.id limit 1;
  v_due := jsonb_build_array(jsonb_build_object('award', v_closed, 'reason', 'CLOSING_DATE_PASSED'), jsonb_build_object('award', v_open, 'reason', 'TIME_PASSED'));
  r := security.cycle_update_start_v1(v_p, v_due, null, 'rolled-back test s2326'); v_run := (r->>'run')::uuid;
  if not exists (select 1 from pipeline.cycle_outcomes o where o.run_id = v_run and o.entity_id = v_closed and o.outcome = 'CHANGED' and o.why = 'CLOSED' and jsonb_array_length(o.receipts) = 1) or not exists (select 1 from pipeline.cycle_outcomes o where o.run_id = v_run and o.entity_id = v_open and o.outcome = 'SAME')
     or public.website_v3_scholarship((select s.stable_key from scholarship.scholarships s where s.id = v_closed)) #>> '{error,code}' is distinct from 'NOT_FOUND' then raise exception '(E) awards: % %', r, (select jsonb_agg(jsonb_build_array(o.outcome, o.why, o.receipts)) from pipeline.cycle_outcomes o where o.run_id = v_run); end if;
  select max(id) into v_ev from pipeline.admin_control_events;
  r := security.cycle_update_start_v1(v_p, v_due, null, 'rolled-back test s2326');
  if (select count(*) from pipeline.cycle_outcomes o where o.run_id = (r->>'run')::uuid and o.outcome = 'SAME') <> 2 or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.area = 'scholarships') then raise exception '(E) again: %', r; end if;
  v_say := v_say || 'awards: 1 closed and off, 1 SAME; again: 2 SAME, nothing written'::text;

  -- (F) a real unit of named courses whose reading cycle ended with an outcome for its courses
  select a.* into u from pipeline.admit_now_units a where a.state = 'done' and a.fields @> array['fees', 'intakes'] and a.course_ids is not null and exists (select 1 from catalogue.course_intakes i where i.course_id = any (a.course_ids[1:40]) and i.status = 'active') and pg_input_is_valid(a.detail->>'read_cycle', 'uuid') and a.created_at > now() - interval '9 days'
     and exists (select 1 from catalogue.course_fees z where z.course_id = any (a.course_ids) and z.status = 'active' and z.fee_type = 'provider_current_tuition' and z.fee_year is not null) order by cardinality(a.course_ids) desc, a.created_at desc limit 1;
  if u.id is null then raise exception 's2326 setup: no ended unit'; end if;
  insert into pipeline.cycle_outcomes (run_id, unit_id, provider_id, entity, entity_id, field, due_reason, before)
  select u.id, u.id, u.provider_id, 'course', c, z, 'TEST', security.cycle_live_value_v1('course', c, z) from unnest(u.course_ids[1:40]) c cross join unnest(array['links', 'fees', 'intakes']) z where z = 'links' or z = any (u.fields);
  perform security.cycle_compare_v1(u.id);
  if exists (select 1 from pipeline.cycle_outcomes o where o.run_id = u.id and (o.outcome is null or o.outcome not in ('SAME', 'HELD', 'GONE') or o.outcome = 'HELD' and o.why is null or o.receipts <> '[]'::jsonb)) then raise exception '(F) nothing changed, but: %', (select jsonb_agg(jsonb_build_array(o.field, o.outcome, o.why)) from pipeline.cycle_outcomes o where o.run_id = u.id); end if;
  v_say := v_say || format('an ended reading cycle (%s; starts %s), nothing changed: %s', u.fields, u.counts->'intakes', (select jsonb_object_agg(z.k, z.n) from (select o.field || ' ' || o.outcome || ' ' || coalesce(o.why, '') k, count(*) n from pipeline.cycle_outcomes o where o.run_id = u.id group by 1) z));
  select o.id, o.after into v_id, v_b from pipeline.cycle_outcomes o where o.run_id = u.id and o.field = 'fees' and o.after is not null order by o.id limit 1;
  for x in select * from (values ('CHANGED', (select jsonb_agg(z.value || jsonb_build_object('amount', (z.value->>'amount')::numeric - 500)) from jsonb_array_elements(v_b) z)), ('FIRST', null),
                              ('LOST', v_b || jsonb_build_array(v_b->0 || jsonb_build_object('amount', (v_b->0->>'amount')::numeric + 500)))) k(want, was) loop
    update pipeline.cycle_outcomes o set outcome = null, before = x.was where o.id = v_id;
    perform security.cycle_compare_v1(u.id);
    if (select o.outcome from pipeline.cycle_outcomes o where o.id = v_id) is distinct from x.want then raise exception '(F) % expected: %', x.want, (select to_jsonb(o) from pipeline.cycle_outcomes o where o.id = v_id); end if;
    v_say := v_say || format('fees %s', x.want);
  end loop;
  -- next year's start beside this year's
  select o.id, o.entity_id into x from pipeline.cycle_outcomes o where o.run_id = u.id and o.field = 'intakes' and jsonb_array_length(o.after) > 0 order by o.id limit 1;
  insert into catalogue.course_intakes select (jsonb_populate_record(i, jsonb_build_object('id', gen_random_uuid(), 'intake_year', i.intake_year + 1, 'start_date', i.start_date + 364, 'application_deadline', null, 'source_intake_key', coalesce(i.source_intake_key, '') || ':test'))).*
    from catalogue.course_intakes i where i.id = (select z.id from catalogue.course_intakes z where z.course_id = x.entity_id and z.status = 'active' order by z.intake_year desc, z.start_date desc limit 1);
  update pipeline.cycle_outcomes o set outcome = null where o.id = x.id; perform security.cycle_compare_v1(u.id);
  if (select o.outcome from pipeline.cycle_outcomes o where o.id = x.id) is distinct from 'NEW_YEAR' then raise exception '(F) NEW_YEAR expected: %', (select to_jsonb(o) from pipeline.cycle_outcomes o where o.id = x.id); end if;
  v_say := v_say || 'starts NEW_YEAR'::text;

  -- (H) release 539: each course that the link and start steps hold keeps its own reason, the same as the step gives for that course alone
  v_p := u.provider_id;
  v_k := array(select c.id from catalogue.courses c where c.id = any (u.course_ids) and c.lifecycle_status = 'active' order by c.id limit 5);
  update pipeline.admit_now_units set state = 'done', finished_at = now() where state in ('queued', 'running');  -- test only: rolled back
  r := security.cycle_update_start_v1(v_p, (select jsonb_agg(jsonb_build_object('course', c, 'fields', jsonb_build_array('links', 'intakes'), 'reason', 'TIME_PASSED')) from unnest(v_k) c), null, 'rolled-back test s2326'); v_run := (r->>'run')::uuid;
  update pipeline.admit_now_units set state = 'running', started_at = now(), phase = 'links', courses = cardinality(course_ids) where id = (r #>> '{units,0,unit}')::uuid;  -- the reading needs the container
  for i in 1 .. 40 loop perform security.admit_now_chunk_v1((r #>> '{units,0,unit}')::uuid, 50); exit when (select state from pipeline.admit_now_units where id = (r #>> '{units,0,unit}')::uuid) <> 'running'; end loop;
  select * into u from pipeline.admit_now_units where id = (r #>> '{units,0,unit}')::uuid;
  if u.state <> 'done' or not u.detail ? 'links_outcomes' or not u.detail ? 'intakes_outcomes' then raise exception '(H) the unit: % % % %', u.state, u.counts, u.last_error, u.detail; end if;
  -- the reasons kept by course add up to the step's own totals: no reason is lost, none is another course's
  for x in select z.f, h.key why, h.value::integer n from (values ('links'), ('intakes')) z(f) cross join lateral jsonb_each_text(coalesce(u.counts #> array[z.f, 'held'], '{}'::jsonb)) h where h.key not like 'READ_NOT_STARTED%' loop
    if (select count(*) from jsonb_each_text(u.detail->(x.f || '_outcomes')) k where x.why = any (string_to_array(k.value, ', '))) not between 1 and x.n then raise exception '(H) % %: % in the totals, by course %', x.f, x.why, x.n, u.detail->(x.f || '_outcomes'); end if;
  end loop;
  if (select count(*) from pipeline.cycle_outcomes o where o.run_id = v_run and o.outcome is not null) <> 10 or exists (select 1 from pipeline.cycle_outcomes o where o.run_id = v_run and o.outcome = 'HELD' and (o.why is null or o.why like '%step counts%' or o.field = 'intakes' and u.detail ? 'read_refused' and o.why not like 'READ_NOT_STARTED%')) then
    raise exception '(H) the outcomes: %', (select jsonb_agg(jsonb_build_array(o.field, o.outcome, o.why)) from pipeline.cycle_outcomes o where o.run_id = v_run); end if;
  v_say := v_say || format('5 courses, one at a time: %s', (select jsonb_object_agg(z.k, z.n) from (select o.field || ' ' || o.outcome || ' ' || coalesce(o.why, '') k, count(*) n from pipeline.cycle_outcomes o where o.run_id = v_run group by 1) z));

  -- closing dates of a real ended reading: the writer's own row for the course, or that it was not read or gave none
  select a.* into u from pipeline.admit_now_units a where a.state = 'done' and 'deadline' = any (a.fields) and pg_input_is_valid(a.detail->>'read_cycle', 'uuid')
     and exists (select 1 from pipeline.mdg_cycles y cross join lateral jsonb_array_elements_text(case when jsonb_typeof(y.jobs) = 'array' then y.jobs else '[]'::jsonb end) j join pipeline.d74_field_batches b on b.job_id::text = j and b.field = 'deadline' join pipeline.d74_row_dispositions d on d.batch_id = b.id and d.course_id is not null where y.id = (a.detail->>'read_cycle')::uuid) order by a.created_at desc limit 1;
  if u.id is null then v_say := v_say || 'no ended unit with closing date rows'::text;
  else
    v_run := gen_random_uuid();
    insert into pipeline.cycle_outcomes (run_id, unit_id, provider_id, entity, entity_id, field, due_reason, before)
    select v_run, u.id, u.provider_id, 'course', c.id, 'deadline', 'TEST', security.cycle_live_value_v1('course', c.id, 'deadline') from (select c.id from catalogue.courses c where c.provider_id = u.provider_id and c.lifecycle_status = 'active' and (u.course_ids is null or c.id = any (u.course_ids))
      order by exists (select 1 from pipeline.d74_row_dispositions d where d.course_id = c.id) desc, c.id limit 40) c;
    perform security.cycle_compare_v1(u.id);
    if exists (select 1 from pipeline.cycle_outcomes o where o.run_id = v_run and (o.outcome is null or o.why is null)) then raise exception '(H) a closing date without a reason: %', (select jsonb_agg(jsonb_build_array(o.outcome, o.why)) from pipeline.cycle_outcomes o where o.run_id = v_run); end if;
    v_say := v_say || format('closing dates of an ended reading: %s', (select jsonb_object_agg(z.k, z.n) from (select o.outcome || ' ' || o.why k, count(*) n from pipeline.cycle_outcomes o where o.run_id = v_run group by 1) z));
  end if;
  raise exception 'CF-DBTEST-PASSED s2326 main: %; % s', array_to_string(v_say, '; '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
