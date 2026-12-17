-- Guards: CF-247 s1994 companion scope correction (SS-Programme-Control #3460 HOLD; approval scope #3452): the intake companion binding needs the
-- university's configured companion pattern and the course's active official link; a page printing CRICOS codes of no active course proves nothing.
-- One rolled-back transaction after s1988 and s1994. Prints PASS/FAIL lines.
begin;
do $t$
declare p uuid; a uuid; j uuid := gen_random_uuid(); ev uuid := gen_random_uuid(); ev2 uuid := gen_random_uuid(); n int; d text;
begin
  select x.id into p from catalogue.providers x where (select count(*) from catalogue.courses c0 where c0.provider_id = x.id) >= 2
     and exists (select 1 from pim.entity_registry r where r.id = x.id) order by x.id limit 1;
  select id into a from catalogue.courses where provider_id = p order by id limit 1;
  update catalogue.courses set lifecycle_status = 'active', canonical_title = 'Master of Fixture Companion Studies' where id = a;
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason) values (j, 'page_text_v1', 'fx', 'fx', 2, 'done', 'fixture', 's1994');
  insert into pipeline.evidence_artifacts (id, entity_id, evidence_type, source_url, storage_path, content_hash, metadata) values
    (ev, p, 'html', 'https://uni.invalid/find/master-of-fixture/how-to-apply/', 'fx/s1994a', 'sha-s1994a', jsonb_build_object('provider_id', p)),
    (ev2, p, 'html', 'https://uni.invalid/find/master-of-fixture/how-to-apply/?x', 'fx/s1994b', 'sha-s1994b', jsonb_build_object('provider_id', p));
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256, recorded_at) values
    (ev, 'page_text_v1', 'fx', j, 'ok', '{"title": "Apply", "headings": [{"level": 1, "text": "Master of Fixture Companion Studies"}], "text": "x", "codes": []}', 'sha-s1994a', now()),
    (ev2, 'page_text_v1', 'fx', j, 'ok', '{"title": "Apply", "headings": [{"level": 1, "text": "Master of Fixture Companion Studies"}], "text": "x", "codes": [{"kind": "cricos", "code": "999999Z"}]}', 'sha-s1994b', now());
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, fenced) values (j, ev, 'page_text_v1', 'fx', 'new', 'done', true), (j, ev2, 'page_text_v1', 'fx', 'new', 'done', true);
  select count(*) into n from security.stored_copy_identity_v1(p, ev) x where x.course_id = a and x.basis = 'exact_title';
  if n = 1 then raise notice 'PASS 1 the exact main heading still proves the course when no code is printed'; else raise notice 'FAIL 1'; end if;
  select count(*) into n from security.stored_copy_identity_v1(p, ev2);
  if n = 0 then raise notice 'PASS 2 a page printing a CRICOS code of no active course proves nothing, whatever its title'; else raise notice 'FAIL 2'; end if;
  d := pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure);
  if d ~ 'or \(p_field = ''intakes'' and identity\.course_id is not null\s+-- s1994[^\n]*\n\s+and exists \(select from catalogue\.course_links l2 where l2\.course_id = identity\.course_id and l2\.status = ''active'''
    then raise notice 'PASS 3 the companion binding needs the course''s active official link'; else raise notice 'FAIL 3'; end if;
  if d ~ 'security\.reader_rule_v1\(p_provider, ''intakes'', ''companion_pages'', ''\[\]''::jsonb\)' and d ~ 'where e\.source_url ~ cp\)'
    then raise notice 'PASS 4 and the university''s configured companion pattern (no rule: no companion binding)'; else raise notice 'FAIL 4'; end if;
  if security.reader_rule_v1(p, 'intakes', 'companion_pages', '[]'::jsonb) = '[]'::jsonb then raise notice 'PASS 5 no university has a companion rule until one is set'; else raise notice 'FAIL 5'; end if;
end $t$;
rollback;
