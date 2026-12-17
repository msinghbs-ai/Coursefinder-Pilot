-- Guards: CF-247 s1988 Engine-ProviderEvidenceRebindIdentity (Platform Admin, approved by name 17 Dec 2026 18:59): a stored copy filed under the
-- university proves a course only when it is owned by that university, read by a signed reading of the same bytes, and exactly one active course
-- matches by CRICOS, own code or exact unique title; a wrong-identity or unread page is never read; rebind v2 never un-reads a healthy binding.
-- One rolled-back transaction after the migration. Prints PASS/FAIL lines.
begin;
do $t$
declare p uuid; q uuid; a uuid; b uuid; c uuid; d uuid; j uuid := gen_random_uuid(); v text; r record; n int;
        u text := 'https://uni.invalid/courses/'; s text := 'sha-';
begin
  select x.id into p from catalogue.providers x where (select count(*) from catalogue.courses c0 where c0.provider_id = x.id) >= 4 order by x.id limit 1;
  select x.id into q from catalogue.providers x where x.id <> p order by x.id limit 1;
  select id into a from catalogue.courses where provider_id = p order by id limit 1;
  select id into b from catalogue.courses where provider_id = p and id <> a order by id limit 1;
  select id into c from catalogue.courses where provider_id = p and id not in (a, b) order by id limit 1;
  select id into d from catalogue.courses where provider_id = p and id not in (a, b, c) order by id limit 1;
  update catalogue.courses set lifecycle_status = 'active' where id in (a, b, c, d);
  update catalogue.courses set canonical_title = 'Graduate Diploma in Fixture Alpha', course_code = '991234A' where id = a;
  update catalogue.courses set canonical_title = 'Master of Fixture Beta', course_code = 'FXOWN1' where id = b;
  update catalogue.courses set canonical_title = 'Bachelor of Fixture Shared', course_code = '991235B' where id = c;
  update catalogue.courses set canonical_title = 'Bachelor of Fixture Shared', course_code = '991236C' where id = d;
  delete from pipeline.manual_locks where entity = 'course' and entity_id in (a, b, c, d);
  insert into catalogue.course_registrations (course_id, scheme, registration_code, status) values (a, 'cricos', '991234A', 'active'), (c, 'cricos', '991235B', 'active'), (d, 'cricos', '991236C', 'active');
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason) values (j, 'page_text_v1', 'fx', 'fx', 8, 'done', 'fixture', 's1988');
  -- copies: (key, entity, reading route, output, fenced, same bytes)
  create temp table fx (k text, ent uuid, route text, out jsonb, fenced boolean, same boolean, ev uuid default gen_random_uuid()) on commit drop;
  insert into fx (k, ent, route, out, fenced, same) values
    ('title_a',   p,    'page_text_v1', '{"title": "Graduate Diploma in Fixture Alpha | Uni", "text": "how to apply"}', true, true),
    ('shared',    p,    'page_text_v1', '{"title": "Bachelor of Fixture Shared | Uni", "text": "how to apply"}', true, true),
    ('unsigned',  p,    'fields_v1',    '{"cricos_codes": ["991234A"]}', false, true),
    ('rehashed',  p,    'fields_v1',    '{"cricos_codes": ["991234A"]}', true, false),
    ('cricos_a',  p,    'fields_v1',    '{"cricos_codes": ["991234A"]}', true, true),
    ('own_b',     p,    'page_text_v1', '{"title": "Postgraduate study", "text": "Course code FXOWN1 apply now"}', true, true),
    ('two_codes', p,    'fields_v1',    '{"cricos_codes": ["991234A", "991235B"]}', true, true),
    ('other_uni', q,    'page_text_v1', '{"title": "Graduate Diploma in Fixture Alpha", "text": ""}', true, true);
  insert into pipeline.evidence_artifacts (id, entity_id, evidence_type, source_url, storage_path, content_hash, metadata)
  select f.ev, f.ent, 'html', u || f.k, 'fx/' || f.k, s || f.k, jsonb_build_object('provider_id', f.ent) from fx f;
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256, recorded_at)
  select f.ev, f.route, 'fx', j, 'ok', f.out, case when f.same then s || f.k else 'other' end, now() from fx f;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, fenced)
  select j, f.ev, f.route, 'fx', 'new', 'done', f.fenced from fx f;

  select * into r from security.stored_copy_identity_v1(p, (select ev from fx where k = 'title_a'));
  if r.course_id = a and r.basis = 'exact_title' then raise notice 'PASS 1 the university''s copy proves the one course by exact title'; else raise notice 'FAIL 1 %', r; end if;
  select count(*) into n from security.stored_copy_identity_v1(p, (select ev from fx where k = 'shared'));
  if n = 0 then raise notice 'PASS 2 a title shared by two courses proves nothing'; else raise notice 'FAIL 2'; end if;
  select count(*) into n from security.stored_copy_identity_v1(p, (select ev from fx where k = 'unsigned'));
  if n = 0 then raise notice 'PASS 3 an unsigned reading proves nothing'; else raise notice 'FAIL 3'; end if;
  select count(*) into n from security.stored_copy_identity_v1(p, (select ev from fx where k = 'rehashed'));
  if n = 0 then raise notice 'PASS 4 a reading of other bytes proves nothing'; else raise notice 'FAIL 4'; end if;
  select * into r from security.stored_copy_identity_v1(p, (select ev from fx where k = 'own_b'));
  if r.course_id = b and r.basis = 'own_code' then raise notice 'PASS 5 the course''s own code printed proves it'; else raise notice 'FAIL 5 %', r; end if;
  select count(*) into n from security.stored_copy_identity_v1(p, (select ev from fx where k = 'two_codes'));
  if n = 0 then raise notice 'PASS 6 two courses'' CRICOS codes on one page prove nothing'; else raise notice 'FAIL 6'; end if;
  select count(*) into n from security.stored_copy_identity_v1(p, (select ev from fx where k = 'other_uni'));
  if n = 0 then raise notice 'PASS 7 another university''s copy proves nothing'; else raise notice 'FAIL 7'; end if;

  delete from pipeline.coverage_course_pages where course_id in (a, b, c, d);
  v := security.course_page_rebind_v1(a, u || 'title_a', 'fixture', 's1988');
  if exists (select 1 from pipeline.coverage_course_pages where course_id = a and read_status = 'read' and identity_basis = 'exact_title' and evidence_id = (select ev from fx where k = 'title_a'))
    then raise notice 'PASS 8 rebind v1 reads the page from the university''s copy'; else raise notice 'FAIL 8 %', v; end if;
  v := security.course_page_rebind_v1(b, u || 'cricos_a', 'fixture', 's1988');
  if exists (select 1 from pipeline.coverage_course_pages where course_id = b and read_status is null and evidence_id is null)
    then raise notice 'PASS 9 another course''s page is never read for this course'; else raise notice 'FAIL 9 %', v; end if;
  v := security.course_page_rebind_v1(c, u || 'shared', 'fixture', 's1988');
  if exists (select 1 from pipeline.coverage_course_pages where course_id = c and read_status is null) then raise notice 'PASS 10 a shared title stays unread'; else raise notice 'FAIL 10 %', v; end if;
  -- v2: B is healthy on its own-code page; a rebind to an unproven page keeps it
  v := security.course_page_rebind_v1(b, u || 'own_b', 'fixture', 's1988');
  v := security.course_page_rebind_v2(b, u || 'shared', 'fixture', 's1988');
  if v like 'kept:%' and exists (select 1 from pipeline.coverage_course_pages where course_id = b and url = u || 'own_b' and read_status = 'read' and identity_basis = 'own_code')
    then raise notice 'PASS 11 rebind v2 never un-reads a healthy binding'; else raise notice 'FAIL 11 %', v; end if;
  v := security.course_page_rebind_v2(a, u || 'title_a', 'fixture', 's1988 again');
  if v not like 'kept:%' and exists (select 1 from pipeline.coverage_course_pages where course_id = a and read_status = 'read')
    then raise notice 'PASS 12 rebind v2 reads a proven page'; else raise notice 'FAIL 12 %', v; end if;
  v := pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure);
  if v ~ 'security\.d74_same_course_page_v1\(p_provider, l\.url, e\.source_url\)\)\s+-- s1988 \(#3452\)[^\n]*\n\s+or \(p_field = ''intakes'' and identity\.course_id is not null\s+and exists \(select from security\.stored_copy_identity_v1\(p_provider, e\.id\) s where s\.course_id = identity\.course_id\)\)\) bound,'
     and v ~ 'having count\(distinct course_id\) = 1' and v ~ 'security\.provider_page_host_v1\(p_provider, e\.source_url\) = ''own'' and \('
    then raise notice 'PASS 13 an own-host companion copy proving the identified course binds intakes only; identity still one course or none'; else raise notice 'FAIL 13'; end if;
end $t$;
rollback;
