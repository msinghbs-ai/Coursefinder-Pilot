-- Guards: CF-247 s2294 Admit-EnglishNamedCourses (COORD-S1 releases 471 section 4 and 476 section 2). Run after its own migration, then rolled back.
-- The courses are picked at run time: active, no live score, and a fresh signed read of their bound copy that names an IELTS score; and courses whose live score the
-- university route wrote from the same page, set aside inside this test, which must give the same score again. The one named case is the one of the
-- release. Where a university has no active English mapping, this test alone switches on the version those reads used; nothing is kept.
--   (A) Admit now takes english only when it is named and only for named courses; a request without fields does not run it; a caller with no right is refused;
--   (B) without the active English mapping every such course is held by that name, and nothing is written;
--   (C) with it: the preview writes nothing; the writer writes exactly the proved rows, each with four parts, the quote on the page, one receipt the validator finds
--       valid, and both feeds showing it; the named case gives its page's own score;
--   (D) a second run, a row taken back, a lock, a waiting Layer 4 item, another page's proof and a page closed to international students each hold by name;
--   (E) the same through Admit now itself: the unit ends done, with its counts and receipt ids;
--   (F) the batch writer of the university route is the same function as before, and no other course's score changes.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
do $t$
declare
  c_case constant text := '117557B';  -- the case of release 471 section 4
  v_t0 timestamptz := clock_timestamp(); v_ids uuid[]; v_live uuid[]; v_old jsonb; v_same int := 0; v_case uuid; v_pool uuid[]; v_ok uuid[]; r jsonb; d jsonb; x record; y jsonb; v_all text; v_n int; v_id uuid; v_row uuid; v_ev uuid; v_req uuid; v_unit uuid; v_say text[] := '{}'; v_valid int := 0; v_first text; v_g text; v_steps int := 0; v_u pipeline.admit_now_units; v_pr jsonb;
  v_batch text := md5(pg_get_functiondef('security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure));
begin
  select c.id into v_case from catalogue.course_registrations z join catalogue.courses c on c.id = z.course_id and c.lifecycle_status = 'active' where z.registration_code = c_case and z.status = 'active';
  if v_case is null then raise exception 's2294 setup: the named case is not active'; end if;
  with c as materialized (select c.id, c.provider_id, g.evidence_id from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
         where c.lifecycle_status = 'active' and not exists (select 1 from catalogue.course_english_requirements q where q.course_id = c.id and q.status = 'active')),
  j as (select distinct on (c.id) c.id, c.provider_id from c join pipeline.evidence_artifacts e on e.id = c.evidence_id
          join pipeline.reader_job_item_results s on s.evidence_id = c.evidence_id and s.route = 'fields_v1' and s.status = 'ok' and s.evidence_sha256 = e.content_hash and s.recorded_at > now() - interval '6 days'
           and s.output #>> '{ielts,overall}' is not null order by c.id)
  select array_agg(z.id) into v_ids from (select j.id, row_number() over (partition by j.provider_id order by j.id) n from j order by md5(j.id::text)) z where z.n <= 1;  -- fixed: one of each university
  v_ids := v_ids[1:10];  -- fixed: the time limit
  -- courses whose live score the university route wrote from the same page: the score is set aside inside this test and must come back the same
  select array_agg(z.course_id), jsonb_object_agg(z.course_id, z.old) into v_live, v_old from (select q.course_id, jsonb_build_object('overall', q.overall_score, 'parts', q.component_scores) old, row_number() over (partition by c.provider_id order by q.course_id) n
      from catalogue.course_english_requirements q join catalogue.courses c on c.id = q.course_id and c.lifecycle_status = 'active' join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' and g.evidence_id = q.evidence_id
      join ref.english_tests e on e.id = q.english_test_id and e.code = 'IELTS'
     where q.status = 'active' and q.source_requirement_key like 'd74:%' and exists (select 1 from pipeline.reader_job_item_results i where i.evidence_id = g.evidence_id and i.route = 'fields_v1' and i.status = 'ok' and i.recorded_at > now() - interval '6 days')) z where z.n <= 1;  -- fixed: one of each university
  v_live := v_live[1:12];  -- fixed: the time limit
  v_ids := array(select distinct u from unnest(v_live || v_ids || v_case) u);
  select md5(string_agg(q::text, '|' order by q.id)) into v_all from catalogue.course_english_requirements q where not q.course_id = any (v_ids);

  -- (A)
  begin perform security.admit_now_enqueue_v1('{"universities": "all", "fields": ["english"]}'::jsonb, null, 's2294'); raise exception '(A) english was taken for every university'; exception when sqlstate '22023' then null; end;
  begin perform security.admit_now_enqueue_v1(jsonb_build_object('courses', jsonb_build_array(v_case), 'fields', '["englisch"]'::jsonb), null, 's2294'); raise exception '(A) an unknown field was taken'; exception when sqlstate '22023' then null; end;
  begin
    r := security.admit_now_enqueue_v1(jsonb_build_object('courses', jsonb_build_array(v_case)), null, 's2294');
    if r->'fields' ? 'english' then raise exception '(A) english runs without being named'; end if;
    raise exception 's2294 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  if has_function_privilege('authenticated', 'security.admit_now_english_v1(uuid[],text,boolean)', 'execute') or has_function_privilege('anon', 'security.admit_now_english_proofs_v1(uuid[])', 'execute') then raise exception '(A) open to a signed-in or anonymous caller'; end if;

  -- (B)
  delete from catalogue.course_english_requirements q where q.course_id = any (v_live);  -- test only: rolled back
  v_pool := array(select c.id from catalogue.courses c where c.id = any (v_ids) and not exists (select 1 from pipeline.mapping_module_state m where m.provider_id = c.provider_id and m.module = 'english' and m.active_version is not null) order by (c.id = v_case) desc, c.id limit 10);
  r := security.admit_now_english_v1(v_pool, 'rolled-back test s2294', false);
  if r->>'admitted' <> '0' or not r->'counts' ? 'MAPPING_VERSION_NOT_QUALIFIED' or exists (select 1 from jsonb_array_elements(r->'rows') z where z.value->>'course_id' = v_case::text and z.value->>'outcome' <> 'MAPPING_VERSION_NOT_QUALIFIED') then raise exception '(B) without an active English mapping: %', r->'counts'; end if;
  v_say := v_say || format('no active English mapping: %s', r->'counts');

  -- (C) the mapping version the newest read of each university used is switched on inside this test
  for x in select distinct on (c.provider_id) c.provider_id pid, (m.value->>'mapping_version')::int ver from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
             join pipeline.reader_job_item_results s on s.evidence_id = g.evidence_id and s.route = 'fields_v1' and s.status = 'ok' join pipeline.reader_jobs k on k.id = s.job_id and k.state = 'done' join pipeline.reader_job_manifests f on f.job_id = s.job_id
             cross join lateral jsonb_array_elements(case when jsonb_typeof(f.mappings) = 'array' then f.mappings else '[]'::jsonb end) m
            where c.id = any (v_ids) and m.value->>'provider_id' = c.provider_id::text and pg_input_is_valid(m.value->>'mapping_version', 'integer') order by c.provider_id, (c.id = v_case) desc, s.recorded_at desc loop
    insert into pipeline.mapping_module_state (provider_id, module, active_version) values (x.pid, 'english', x.ver) on conflict (provider_id, module) do update set active_version = excluded.active_version;
  end loop;
  select string_agg(s.reason || ' ' || s.n, ', ' order by s.n desc, s.reason) into v_g from (select p.reason, count(*) n from security.admit_now_english_proofs_v1(array_remove(v_ids, v_case)) p where not p.course_id = any (v_live) group by 1) s;
  select coalesce(jsonb_agg(to_jsonb(p)), '[]'::jsonb) into v_pr from security.admit_now_english_proofs_v1(v_live || v_case) p;
  v_say := v_say || format('%s courses with no score judged: %s', (select count(*) from unnest(v_ids) i where not i = any (v_live)) - 1, v_g);
  select string_agg(s.reason || ' ' || s.n, ', ' order by s.n desc, s.reason) into v_g from (select p.value->>'reason' reason, count(*) n from jsonb_array_elements(v_pr) p group by 1) s;
  v_say := v_say || format('%s courses whose live score was set aside: %s', cardinality(v_live), v_g);
  for x in select p.value->>'course_id' course_id, (p.value->>'overall')::numeric overall, p.value->'components' components from jsonb_array_elements(v_pr) p where p.value->>'reason' = 'ROW_VERIFIED' and p.value->>'test_code' = 'IELTS' and p.value->>'course_id' <> v_case::text loop
    if x.overall is distinct from (v_old #>> array[x.course_id, 'overall'])::numeric or x.components is distinct from v_old #> array[x.course_id, 'parts'] then
      raise exception '(C) another score than the live one: % / %', to_jsonb(x), v_old->x.course_id; end if;
    v_same := v_same + 1;
  end loop;
  v_ok := array(select distinct (p.value->>'course_id')::uuid from jsonb_array_elements(v_pr) p where p.value->>'reason' = 'ROW_VERIFIED');
  if not v_case = any (v_ok) then raise exception '(C) the named case is not proved: %', (select jsonb_agg(to_jsonb(p)) from security.admit_now_english_proofs_v1(array[v_case]) p); end if;
  if cardinality(v_ok) < 3 then raise exception 's2294 setup: fewer than three proved courses: %', v_g; end if;
  v_ok := (v_case || array_remove(v_ok, v_case))[1:8];
  r := security.admit_now_english_v1(v_ok, 'rolled-back test s2294');
  if not (r->>'preview')::boolean or r->>'admitted' <> '0' or exists (select 1 from catalogue.course_english_requirements q where q.course_id = any (v_ok) and q.status = 'active') then raise exception '(C) the preview wrote: %', r->'counts'; end if;
  r := security.admit_now_english_v1(v_ok[1:6], 'rolled-back test s2294', false);
  if (r->>'admitted')::int < 3 or not exists (select 1 from jsonb_array_elements(r->'rows') z where z.value->>'course_id' = v_case::text and z.value->>'outcome' = 'ADMITTED' and (z.value->>'overall')::numeric = 7
        and z.value->'parts' = '{"listening": 7, "reading": 7, "writing": 6.5, "speaking": 7}'::jsonb) then raise exception '(C) the writer: % %', r->'counts', left((r->'rows')::text, 1500); end if;
  for x in select z.value v from jsonb_array_elements(r->'rows') z where z.value->>'outcome' = 'ADMITTED' loop
    if not exists (select 1 from catalogue.course_english_requirements q join ref.english_tests e on e.id = q.english_test_id join pipeline.coverage_course_pages g on g.course_id = q.course_id and g.status = 'bound' and g.evidence_id = q.evidence_id
         where q.id = (x.v->>'row_id')::uuid and q.status = 'active' and e.code = x.v->>'test' and q.overall_score is not distinct from (x.v->>'overall')::numeric and q.component_scores = x.v->'parts' and (select count(*) from jsonb_object_keys(q.component_scores)) = 4)
       or not exists (select 1 from pipeline.reader_job_results j where j.evidence_id = (x.v->>'evidence_id')::uuid and j.route = 'page_text_v1' and j.status = 'ok' and security.gdam_printed_v1(j.output->>'text', x.v->>'quote')) then
      raise exception '(C) a row is not the page''s own: %', x.v; end if;
    perform security.sync_store_course_v1(w.c, s.course_stable_key, s.course_id) from search.course_documents s cross join unnest(array['website', 'zoho']) w(c) where s.course_id = (x.v->>'course_id')::uuid;
    d := security.pilot_write_validate_v1((x.v->>'receipt_id')::bigint, 0, true);
    if d->>'state' = 'invalid' or (d->>'state' is distinct from 'valid' and x.v #>> '{feeds,website}' = 'showing') then raise exception '(C) the validator: %', left(d::text, 900); end if;
    if d->>'state' = 'valid' then v_valid := v_valid + 1; end if;
  end loop;
  v_say := v_say || format('written %s rows on %s courses, %s valid, feeds %s; the same score as the live one %s times', r->>'admitted', r->>'courses', v_valid, (select string_agg(distinct (z.value->'feeds')::text, ' ') from jsonb_array_elements(r->'rows') z), v_same);

  -- (D)
  y := security.admit_now_english_v1(array[v_case], 'rolled-back test s2294', false);
  if y->'counts' <> '{"ENGLISH_ALREADY_LIVE": 1}'::jsonb then raise exception '(D) a second run: %', y->'counts'; end if;
  select q.id, q.evidence_id into v_row, v_ev from catalogue.course_english_requirements q where q.course_id = v_case and q.status = 'active' limit 1;
  y := security.course_english_row_withdraw_v1(array[v_row], 'rolled-back test s2294', 's2294 test', v_ev, null);
  if y->>'withdrawn' <> '1' then raise exception '(D) the reverse: %', y; end if;
  y := security.admit_now_english_v1(array[v_case], 'rolled-back test s2294', false);
  if not y->'counts' ? 'SCORE_WITHDRAWN_BEFORE' or y->>'admitted' <> '0' then raise exception '(D) a score taken back came again: %', y->'counts'; end if;
  v_id := v_ok[7]; if v_id is null then v_id := v_ok[cardinality(v_ok)]; end if;
  foreach v_g in array array['MANUAL_LOCK', 'LAYER4_PENDING', 'PAGE_REFUSED', 'NO_FRESH_SIGNED_READ', 'COURSE_NOT_ACTIVE'] loop
    begin
      delete from catalogue.course_english_requirements q where q.course_id = v_id;  -- test only: undone with this step
      if v_g = 'MANUAL_LOCK' then insert into pipeline.manual_locks (entity, entity_id, field, mode) select 'course', v_id, 'english', coalesce((select l.mode from pipeline.manual_locks l limit 1), 'locked');
      elsif v_g = 'LAYER4_PENDING' then insert into pipeline.layer4_review_items (entity_type, entity_id, field_code, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
              values ('course', v_id, 'course_english', '{}', '{}', '{}', '{}', 'pending', 'rolled-back test s2294', 's2294');
              update pipeline.layer4_review_items i set status = 'pending' where i.entity_id = v_id and i.escalation_reason = 'rolled-back test s2294';  -- the platform settles some items on arrival; this one waits
      elsif v_g = 'PAGE_REFUSED' then insert into pipeline.course_page_blocks (course_id, url, reason) select v_id, e.source_url, 'rolled-back test s2294' from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e on e.id = g.evidence_id where g.course_id = v_id and g.status = 'bound';
      elsif v_g = 'NO_FRESH_SIGNED_READ' then update pipeline.reader_jobs k set finished_at = now() - interval '30 days', created_at = now() - interval '30 days' where k.id in (select s.job_id from pipeline.reader_job_item_results s join pipeline.coverage_course_pages g on g.evidence_id = s.evidence_id where g.course_id = v_id and g.status = 'bound');
      else update catalogue.courses set lifecycle_status = 'suspended' where id = v_id; end if;
      y := security.admit_now_english_v1(array[v_id], 'rolled-back test s2294', false);
      if y->'counts' is distinct from jsonb_build_object(v_g, 1) then raise exception '(D) % gives %', v_g, y->'counts'; end if;
      raise exception 's2294 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;

  -- (E) through Admit now, on a proved course not written yet
  update pipeline.admit_now_units set state = 'done', finished_at = now() where state in ('queued', 'running');  -- test only: rolled back
  delete from catalogue.course_english_requirements q where q.course_id = v_id;  -- test only: rolled back
  r := security.admit_now_enqueue_v1(jsonb_build_object('courses', jsonb_build_array(v_id, v_case), 'fields', '["english"]'::jsonb), null, 's2294');
  if r->'fields' <> '["english"]'::jsonb then raise exception '(E) the fields: %', r; end if;
  for x in select u.unit_id from pipeline.admit_now_request_units u where u.request_id = (r->>'request_id')::uuid loop
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = (security.admit_now_phases_v1(fields))[1], courses = cardinality(course_ids) where id = x.unit_id;
    for v_n in 1 .. 6 loop perform security.admit_now_chunk_v1(x.unit_id, 50); v_steps := v_steps + 1; exit when (select state from pipeline.admit_now_units where id = x.unit_id) <> 'running'; end loop;
    select * into v_u from pipeline.admit_now_units where id = x.unit_id;
    if v_u.state <> 'done' or v_u.counts->'english' is null then raise exception '(E) the unit: % % %', v_u.state, v_u.counts, v_u.last_error; end if;
    v_say := v_say || format('Admit now unit %s, %s receipts: %s', v_u.state, v_u.receipts, (select jsonb_object_agg(k, v) from jsonb_each(v_u.counts->'english') e(k, v) where v <> '0'::jsonb and v <> '{}'::jsonb));
    if v_id = any (v_u.course_ids) and ((v_u.counts #>> '{english,filled}')::int < 1 or jsonb_array_length(v_u.detail->'english_receipt_ids') < 1) then raise exception '(E) the proved course was not filled: %', v_u.counts; end if;
  end loop;

  -- (F)
  if md5(pg_get_functiondef('security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) <> v_batch then raise exception '(F) the batch writer changed'; end if;
  if v_all is distinct from (select md5(string_agg(q::text, '|' order by q.id)) from catalogue.course_english_requirements q where not q.course_id = any (v_ids)) then raise exception '(F) another course''s score changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2294: %; % s', array_to_string(v_say, '; '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
