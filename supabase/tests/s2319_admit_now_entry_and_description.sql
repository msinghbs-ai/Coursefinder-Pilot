-- Guards: CF-247 s2319 AdmitNow-EntryAndDescription (COORD-S1 release 513 section 1). Run after its own migration, then rolled back.
-- Universities and courses are picked at run time. The container is not called: a request to it leaves the database only when a transaction is kept, and this one is not. Where the test needs a
-- signed reading it stores one made from the course's own stored page text ("invented" below). Only one university has every entry wording rule set live; the second one gets the missing
-- rules here, copied from the first.
--   (A) both fields run only when named and only for named courses; an unknown course code is refused by name; no caller without the service role gets the due readings;
--   (B) the due readings of named subjects are those of the whole list for these courses, and no others;
--   (C) description, at two universities: written with a receipt, unchanged, held by the writer's own reason, and a writer that stops fails its course by name; the text is the proved one;
--   (D) entry wording: a course without a signed reading makes the unit wait after one request that names that course alone, and nothing is written; once answered: written, unchanged, held,
--       a bound page without a stored copy held; each course's outcome is kept;
--   (E) a reader that does not answer, and one that answers that it could not: held as NO_SIGNED_READING, never without a reason; a reader that was busy is asked again;
--   (F) the same at a second university.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; r jsonb; d jsonb; x record; y record; u pipeline.admit_now_units; v_unit uuid; v_pool uuid[]; v_ids uuid[]; v_ok uuid[]; v_held uuid; v_full uuid; v_n int; v_m int; v_before bigint;
  v_p uuid; v_p2 uuid; v_new uuid; v_late uuid; v_live uuid; v_none uuid; v_nocopy uuid; v_ver uuid; v_build text := security.reader_build_intended_v1()->>'build'; v_code text; v_req bigint; v_txt text; v_at int; v_key text;
begin
  update pipeline.admit_now_units set state = 'done', finished_at = now() where state in ('queued', 'running');  -- test only: rolled back

  -- (A)
  select c.id into v_full from catalogue.courses c where c.lifecycle_status = 'active' and nullif(btrim(coalesce(c.description, '')), '') is not null limit 1;
  foreach v_key in array string_to_array('entry_wording description', ' ') loop
    begin perform security.admit_now_enqueue_v1(jsonb_build_object('universities', 'all', 'fields', jsonb_build_array(v_key)), null, 's2319'); raise exception '(A) % was taken for every university', v_key; exception when sqlstate '22023' then null; end;
  end loop;
  begin perform security.admit_now_enqueue_v1(jsonb_build_object('courses', jsonb_build_array(v_full), 'fields', '["wording"]'::jsonb), null, 's2319'); raise exception '(A) an unknown field was taken'; exception when sqlstate '22023' then null; end;
  begin
    r := security.admit_now_enqueue_v1(jsonb_build_object('courses', jsonb_build_array(v_full, 'no such course')), null, 's2319');
    if r->'fields' ? 'entry_wording' or r->'fields' ? 'description' then raise exception '(A) a field runs without being named: %', r->'fields'; end if;
    if r #>> '{refused,0,reason}' is distinct from 'NOT_AN_ACTIVE_COURSE' then raise exception '(A) the unknown course: %', r->'refused'; end if;
    raise exception 's2319 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  if has_function_privilege('authenticated', 'public.svc_untether_op_requests_v2(text,uuid,integer,uuid[])', 'execute') or has_function_privilege('authenticated', 'security.admit_now_entry_wording_v1(uuid)', 'execute') then raise exception '(A) open to a signed-in caller'; end if;

  -- (C) description: up to one proved course of each of two universities, one held, one that has a description
  select array_agg(z.id) into v_pool from (select distinct c.id, md5(c.id::text) h from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
      join pipeline.reader_job_results s on s.evidence_id = g.evidence_id and s.route = 'description_v1' and s.status = 'ok' and s.output->>'status' = 'read' and s.output->>'source' = 'section'
     where c.lifecycle_status = 'active' and nullif(btrim(coalesce(c.description, '')), '') is null order by h limit 160) z;  -- fixed: the time limit
  select array_agg(z.course_id) into v_ok from (select distinct on (p.provider_id) p.course_id from security.admit_now_description_proofs_v1(v_pool) p where p.reason = 'ROW_VERIFIED' order by p.provider_id, p.course_id limit 3) z;
  select p.course_id into v_held from security.admit_now_description_proofs_v1(v_pool[1:60]) p where p.reason like 'DESCRIPTION\_%' limit 1;
  if coalesce(cardinality(v_ok), 0) < 3 or v_held is null then raise exception 's2319 setup: % proved, held %', v_ok, v_held; end if;
  select max(id) into v_before from pipeline.admin_control_events;
  r := security.admit_now_enqueue_v1(jsonb_build_object('courses', to_jsonb(v_ok[1:2] || v_held || v_full), 'fields', '["description"]'::jsonb), null, 's2319');
  v_n := 0; v_m := 0; d := '{}';
  for x in select ru.unit_id from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid loop
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = (security.admit_now_phases_v1(fields))[1], courses = cardinality(course_ids) where id = x.unit_id;
    for i in 1 .. 8 loop perform security.admit_now_chunk_v1(x.unit_id, 50); exit when (select state from pipeline.admit_now_units where id = x.unit_id) <> 'running'; end loop;
    select * into u from pipeline.admit_now_units where id = x.unit_id;
    if u.state <> 'done' then raise exception '(C) the unit: % % %', u.state, u.counts, u.last_error; end if;
    v_n := v_n + (u.counts #>> '{description,filled}')::int; v_m := v_m + jsonb_array_length(u.detail->'description_receipt_ids'); d := d || (u.detail->'description_outcomes');
  end loop;
  if v_n <> 2 or v_m <> 2 or d->>v_full::text <> 'FIELD_ALREADY_FILLED' or d->>v_held::text not like 'DESCRIPTION\_%' then raise exception '(C) %, % receipts, %', v_n, v_m, d; end if;
  if (select count(*) from pipeline.admin_control_events e join catalogue.courses c on c.id::text = e.target where e.id > v_before and e.detail->>'contract' = 'pilot_write_v1' and e.detail->>'field' = 'description' and c.id = any (v_ok[1:2])
         and c.description = e.detail #>> '{after,description}' and (select bool_and(security.gdam_printed_v1(t.output->>'text', q)) from jsonb_array_elements_text(e.detail->'quotes') q
             cross join lateral (select z.output from pipeline.reader_job_results z where z.evidence_id = (e.detail #>> '{evidence,id}')::uuid and z.route = 'page_text_v1' and z.status = 'ok' order by z.recorded_at desc limit 1) t)) <> 2 then
    raise exception '(C) a written description has no receipt, or is not the page''s own'; end if;
  v_say := v_say || format('description: %s written at %s universities, held %s, one unchanged', v_n, (select count(distinct c.provider_id) from catalogue.courses c where c.id = any (v_ok[1:2])), d->>v_held::text);
  -- the writer stops (its limit of courses in one call cannot be read): the course fails by name and the unit says why
  begin
    update pipeline.platform_toolset_settings set value = '"none"' where toolset_key = 'pipeline' and key = 'admit_now.description_courses_per_call';
    r := security.admit_now_enqueue_v1(jsonb_build_object('courses', jsonb_build_array(v_ok[3]), 'fields', '["description"]'::jsonb), null, 's2319');
    select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null, courses = 1 where id = v_unit;
    for i in 1 .. 4 loop perform security.admit_now_chunk_v1(v_unit, 50); end loop;
    select * into u from pipeline.admit_now_units where id = v_unit;
    if u.state <> 'failed' or u.counts #>> '{description,failed}' <> '1' or coalesce(u.last_error, '') = '' then raise exception '(C) a stopped writer: % % %', u.state, u.counts, u.last_error; end if;
    v_say := v_say || format('a stopped writer: failed 1, "%s"', left(u.last_error, 60));
    raise exception 's2319 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;

  -- (B), (D), (E) at the university whose entry wording rules are set
  select a.provider_id into v_p from (select c.provider_id, count(*) n from pipeline.untether_op_answers o join catalogue.courses c on c.id = nullif(o.answer #>> '{result,course}', '')::uuid where o.operation = 'entry_clause' and o.reader_build = v_build group by 1) a order by a.n desc limit 1;
  if v_p is null then raise exception 's2319 setup: no signed entry clause reading on the confirmed build'; end if;
  v_pool := array(select c.id from catalogue.courses c where c.provider_id = v_p and c.lifecycle_status = 'active' order by c.id);
  select jsonb_object_agg(p.course_id, p.reason) into d from security.admit_now_entry_clause_proofs_v1(v_pool) p;
  -- two courses whose page gave no clause are made unread again: their stored answers are set aside inside this test, so it does not depend on what is still due today
  v_ids := (array(select k::uuid from jsonb_each_text(d) e(k, w) where w = 'NO_ENTRY_CLAUSE' or w = 'NO_START_HEADING' order by k desc))[1:2];
  delete from pipeline.untether_op_answers o where o.operation = 'entry_clause' and o.reader_build = v_build and (o.answer #>> '{result,course}')::uuid = any (v_ids);  -- test only: rolled back
  select jsonb_object_agg(p.course_id, p.reason) into d from security.admit_now_entry_clause_proofs_v1(v_pool) p;
  if exists (select 1 from security.admit_now_entry_clause_proofs_v1(v_pool) p where p.reason = 'ROW_VERIFIED' and p.clause is null) then raise exception '(D) a proof without a clause'; end if;
  r := public.svc_untether_op_requests_v1('entry_clause', v_p, 100);
  v_ids := array(select k::uuid from jsonb_each_text(d) e(k, w) where w = 'NO_SIGNED_READING' order by k);
  if cardinality(v_ids) < 2 then raise exception 's2319 setup: % courses without a signed reading', cardinality(v_ids); end if;
  v_new := v_ids[1]; v_late := v_ids[2];
  if (public.svc_untether_op_requests_v2('entry_clause', v_p, 100, v_pool)->'requests') is distinct from r->'requests' then raise exception '(B) all the courses named: another list than the whole one'; end if;
  select count(*) n, bool_and(q.value #>> '{input,course}' = v_new::text) only_it into y from jsonb_array_elements(public.svc_untether_op_requests_v2('entry_clause', v_p, 100, array[v_new])->'requests') q;
  if y.n < 1 or not y.only_it then raise exception '(B) one course named: % readings, only its own %', y.n, y.only_it; end if;
  v_say := v_say || format('due readings: whole list %s, one course %s', jsonb_array_length(r->'requests'), y.n);
  select k::uuid into v_live from jsonb_each_text(d) e(k, w) where w = 'ENTRY_ALREADY_LIVE' order by k limit 1;
  select k::uuid into v_none from jsonb_each_text(d) e(k, w) where w = 'NO_ENTRY_CLAUSE' order by k limit 1;
  select c.course_id into v_nocopy from pipeline.coverage_course_pages c where c.course_id = any (v_pool) and c.status = 'bound' and c.evidence_id is null and d->>c.course_id::text = 'NO_BOUND_PAGE' limit 1;
  select p.course_id into v_ver from security.admit_now_entry_clause_proofs_v1(array(select k::uuid from jsonb_each_text(d) e(k, w) where w = 'ROW_VERIFIED')) p
   where security.course_entry_clause_submit_v1(p.course_id, p.evidence_id, p.start_at, p.clause_length, p.clause, 'rolled-back test s2319', true)->>'outcome' = 'write' order by p.course_id limit 1;
  if v_live is null or v_none is null or v_ver is null then raise exception 's2319 setup: live %, none %, proved %', v_live, v_none, v_ver; end if;

  r := security.admit_now_enqueue_v1(jsonb_build_object('courses', to_jsonb(array_remove(array[v_ver, v_none, v_live, v_nocopy, v_new], null)), 'fields', '["entry_wording"]'::jsonb), null, 's2319');
  select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
  update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null, courses = cardinality(course_ids) where id = v_unit;
  perform security.admit_now_chunk_v1(v_unit, 50); r := security.admit_now_chunk_v1(v_unit, 50);
  select * into u from pipeline.admit_now_units where id = v_unit; v_req := (u.detail #>> '{entry_wording_reading,request}')::bigint;
  if r->>'state' <> 'waiting' or u.next_check_at is null or u.counts ? 'entry_wording' then raise exception '(D) the unit does not wait: % %', r, u.counts; end if;
  select convert_from(q.body, 'utf8')::jsonb into d from net.http_request_queue q where q.id = v_req;
  if d->'subjects' is distinct from jsonb_build_array(v_new) or d->>'action' <> 'ops_read' or d->>'operation' <> 'entry_clause' or d->>'provider_id' <> v_p::text then raise exception '(D) the request: %', d; end if;
  if exists (select 1 from catalogue.course_entry_requirements q where q.course_id = v_ver and q.status = 'active' and q.provenance->>'contract' = 's2226') then raise exception '(D) written before the reading'; end if;

  -- the answer comes: an invented signed reading of the course's own copy
  v_code := coalesce(security.reader_build_image_code_v1(), v_build);
  for y in select q.value v from jsonb_array_elements(public.svc_untether_op_requests_v2('entry_clause', v_p, 100, array[v_new])->'requests') q loop
    v_txt := y.v->>'text'; v_at := position(' ' in v_txt);
    d := public.svc_untether_op_answer_store_v1('entry_clause', (y.v->>'evidence_id')::uuid, y.v->'ref', jsonb_build_object('ok', true, 'op', 'entry_clause', 'build', v_code, 'signature', repeat('a', 64), 'unbacked_values', '[]'::jsonb,
           'evidence_sha256', y.v #>> '{ref,copy}', 'request', jsonb_build_object('evidence_id', y.v->>'evidence_id'), 'result', jsonb_build_object('hold', null, 'span', 's1', 'course', v_new, 'lines', 1),
           'spans', jsonb_build_array(jsonb_build_object('id', 's1', 'start', v_at, 'end', v_at + 120, 'text', substr(v_txt, v_at + 1, 120)))), 's2319 test');
    if d->>'stored' <> 'true' then raise exception 's2319 setup: the invented reading: %', d; end if;
  end loop;
  insert into net._http_response (id, status_code, content, timed_out) values (v_req, 200, '{"ok":true,"due":1,"asked":1,"stored":1,"refused":{},"stopped":null}', false);
  for i in 1 .. 6 loop perform security.admit_now_chunk_v1(v_unit, 50); exit when (select state from pipeline.admit_now_units where id = v_unit) <> 'running'; end loop;
  select * into u from pipeline.admit_now_units where id = v_unit; d := u.detail->'entry_wording_outcomes';
  if u.state <> 'done' or d->>v_ver::text <> 'ADMITTED' or d->>v_live::text <> 'ENTRY_ALREADY_LIVE' or d->>v_none::text <> 'NO_ENTRY_CLAUSE' or (v_nocopy is not null and d->>v_nocopy::text <> 'NO_BOUND_PAGE')
     or (d->>v_new::text <> 'ADMITTED' and d->>v_new::text not like 'LAYER4\_%') or (u.counts #>> '{entry_wording,filled}')::int < 1 or u.counts #>> '{entry_wording,unchanged}' <> '1'
     or jsonb_array_length(u.detail->'entry_wording_receipt_ids') <> (u.counts #>> '{entry_wording,filled}')::int or u.detail #>> '{entry_wording_reading,left}' <> '0' then
    raise exception '(D) the unit: % % % % %', u.state, u.counts, d, u.detail->'entry_wording_reading', u.last_error; end if;
  if not exists (select 1 from catalogue.course_entry_requirements q join pipeline.admin_control_events e on e.target = q.id::text and e.id = any (array(select z::bigint from jsonb_array_elements_text(u.detail->'entry_wording_receipt_ids') z)) where q.course_id = v_ver and q.status = 'active') then
    raise exception '(D) the row has no receipt of this unit'; end if;
  v_say := v_say || format('entry wording: counts %s; the newly read course %s', u.counts->'entry_wording', d->>v_new::text);

  -- (E) two readers: one busy and then unable, one silent
  for y in select * from (values (1, 'busy, then unable'), (2, 'silent')) k(n, what) loop
    begin
      r := security.admit_now_enqueue_v1(jsonb_build_object('courses', jsonb_build_array(v_late), 'fields', '["entry_wording"]'::jsonb), null, 's2319');
      select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
      update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null, courses = 1 where id = v_unit;
      v_m := 0;
      for i in 1 .. 16 loop
        perform security.admit_now_chunk_v1(v_unit, 50); v_m := i;
        select * into u from pipeline.admit_now_units where id = v_unit; exit when u.state <> 'running';
        v_req := (u.detail #>> '{entry_wording_reading,request}')::bigint;
        if y.n = 1 and v_req is not null and not exists (select 1 from net._http_response h where h.id = v_req) then
          insert into net._http_response (id, status_code, content, timed_out) values (v_req, case when u.detail #>> '{entry_wording_reading,asks}' = '1' then 409 else 200 end,
                 case when u.detail #>> '{entry_wording_reading,asks}' = '1' then '{"ok":false,"error":"GATE:busy"}' else '{"ok":true,"due":1,"asked":1,"stored":0,"refused":{"NO_SUCH_HEADING":1},"stopped":null}' end, false);
        end if;
      end loop;
      if u.state <> 'done' or u.counts #> '{entry_wording,held}' is distinct from '{"NO_SIGNED_READING": 1}'::jsonb or u.detail #>> '{entry_wording_reading,left}' <> '1' or (y.n = 1 and u.detail #>> '{entry_wording_reading,asks}' <> '2') then
        raise exception '(E) %: % % % after % steps', y.what, u.state, u.counts, u.detail->'entry_wording_reading', v_m; end if;
      v_say := v_say || format('reader %s: held NO_SIGNED_READING after %s steps, %s', y.what, v_m, u.detail #> '{entry_wording_reading,answer}');
      raise exception 's2319 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;

  -- (F) a second university: the missing rules are copied from the first one, inside this test
  v_ok := '{}'; v_n := 0;
  for x in select r0.provider_id pid from pipeline.reader_rules r0 where r0.state = 'active' and r0.field = 'aer' and r0.rule_key = 'heading_sections' and r0.provider_id <> v_p order by r0.provider_id limit 4 loop
    foreach v_key in array string_to_array('clause_fee_line_patterns clause_footnote_mark_patterns', ' ') loop
      if jsonb_typeof(security.reader_rule_v1(x.pid, 'aer', v_key, null)) is distinct from 'array' then
        perform security.reader_rule_set_v1('provider', x.pid, 'aer', v_key, security.reader_rule_v1(v_p, 'aer', v_key, null), 's2319 rolled-back proof'); end if;
    end loop;
    v_pool := array(select c.id from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' join pipeline.evidence_artifacts e on e.id = g.evidence_id
        where c.provider_id = x.pid and c.lifecycle_status = 'active' and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active')
          and exists (select 1 from pipeline.reader_job_results z where z.evidence_id = e.id and z.route = 'fields_v1' and z.status = 'ok' and z.evidence_sha256 = e.content_hash and jsonb_path_exists(z.output, '$.d74_proof.rows[*].checks ? (@.international_view == true)'))
        order by md5(c.id::text) limit 12);
    continue when cardinality(v_pool) = 0;
    select array_agg(p.course_id order by p.course_id) into v_ids from security.admit_now_entry_clause_proofs_v1(v_pool) p where p.reason = 'NO_SIGNED_READING';
    continue when coalesce(cardinality(v_ids), 0) < 2;
    v_ids := v_ids[1:3]; v_p2 := x.pid;
    -- the last one is left without an answer that can be taken: a reading that found no clause
    for y in select q.value v, (q.value #>> '{input,course}')::uuid cid from jsonb_array_elements(public.svc_untether_op_requests_v2('entry_clause', v_p2, 100, v_ids)->'requests') q loop
      v_txt := y.v->>'text'; v_at := position(' ' in v_txt);
      perform public.svc_untether_op_answer_store_v1('entry_clause', (y.v->>'evidence_id')::uuid, y.v->'ref', jsonb_build_object('ok', true, 'op', 'entry_clause', 'build', v_code, 'signature', repeat('a', 64), 'unbacked_values', '[]'::jsonb,
             'evidence_sha256', y.v #>> '{ref,copy}', 'request', jsonb_build_object('evidence_id', y.v->>'evidence_id'))
             || case when y.cid = v_ids[cardinality(v_ids)] then jsonb_build_object('result', jsonb_build_object('hold', 'NO_START_HEADING', 'course', y.cid), 'spans', '[]'::jsonb)
                     else jsonb_build_object('result', jsonb_build_object('hold', null, 'span', 's1', 'course', y.cid, 'lines', 1), 'spans', jsonb_build_array(jsonb_build_object('id', 's1', 'start', v_at, 'end', v_at + 120, 'text', substr(v_txt, v_at + 1, 120)))) end, 's2319 test');
    end loop;
    r := security.admit_now_enqueue_v1(jsonb_build_object('courses', to_jsonb(v_ids), 'fields', '["entry_wording"]'::jsonb), null, 's2319');
    select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null, courses = cardinality(course_ids) where id = v_unit;
    for i in 1 .. 6 loop perform security.admit_now_chunk_v1(v_unit, 50); exit when (select state from pipeline.admit_now_units where id = v_unit) <> 'running'; end loop;
    select * into u from pipeline.admit_now_units where id = v_unit;
    if u.state <> 'done' or u.detail ? 'entry_wording_reading' or u.detail #>> array['entry_wording_outcomes', v_ids[cardinality(v_ids)]::text] <> 'NO_START_HEADING' then raise exception '(F) the unit: % % %', u.state, u.counts, u.detail; end if;
    v_n := (u.counts #>> '{entry_wording,filled}')::int;
    v_say := v_say || format('a second university: %s', (select jsonb_object_agg(k, c) from (select w k, count(*) c from jsonb_each_text(u.detail->'entry_wording_outcomes') e(q, w) group by 1) z));
    exit when v_n > 0;
  end loop;
  if v_n < 1 then raise exception '(F) no second university took an entry wording: %', v_say; end if;
  raise exception 'CF-DBTEST-PASSED s2319: %; % s', array_to_string(v_say, '; '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
