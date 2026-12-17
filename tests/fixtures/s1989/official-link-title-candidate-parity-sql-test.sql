-- Guards: CF-247 s1989 Engine-OfficialLinkTitleCandidateParity, including the D74 intake identity check (Platform Admin, approved by name
-- 17 Dec 2026 18:59; COORD-S1 #3434): a university-filed stored copy whose title or main heading is an unlinked course's exact unique title is a link
-- candidate proved as exact_title, in Australia and outside it; a shared title is never proposed; the intake identity takes the exact title only.
-- One rolled-back transaction after the s1988 and s1989 migrations. Prints PASS/FAIL lines.
begin;
do $t$
declare p uuid; z uuid; a uuid := gen_random_uuid(); c uuid := gen_random_uuid(); d uuid := gen_random_uuid(); n1 uuid := gen_random_uuid();
        n2 uuid := gen_random_uuid(); j uuid := gen_random_uuid(); n int; v text;
begin
  select x.id into p from catalogue.providers x join ref.countries k on k.id = x.country_id where k.iso_alpha2 = 'AU' and exists (select 1 from pim.entity_registry r where r.id = x.id) order by x.id limit 1;
  select x.id into z from catalogue.providers x join ref.countries k on k.id = x.country_id where k.iso_alpha2 = 'NZ' order by x.id limit 1;
  insert into pim.entity_registry (id, entity_type, stable_key) select z, 'provider', 's1989-fx-nz-' || z where not exists (select 1 from pim.entity_registry r where r.id = z);
  insert into pim.entity_registry (id, entity_type, stable_key) select x.id, 'course', x.k from (values (a, 's1989-fx-a'), (c, 's1989-fx-c'), (d, 's1989-fx-d'), (n1, 's1989-fx-n1'), (n2, 's1989-fx-n2')) x(id, k);
  insert into catalogue.courses (id, stable_key, provider_id, canonical_title, lifecycle_status) values
    (a,  's1989-fx-a',  p, 'Graduate Diploma in Fixture Communications', 'active'),
    (c,  's1989-fx-c',  p, 'Bachelor of Fixture Shared Studies', 'active'),
    (d,  's1989-fx-d',  p, 'Bachelor of Fixture Shared Studies', 'active'),
    (n1, 's1989-fx-n1', z, 'Master of Fixture Overseas Practice', 'active'),
    (n2, 's1989-fx-n2', z, 'Bachelor of Fixture Overseas Arts', 'active');
  perform security.reader_rule_set_v1('provider', x, 'all', 'official_link_bases', '["cricos_code", "adapter_code", "exact_title"]'::jsonb, 's1989 fixture')
     from unnest(array[p, z]) x;
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason) values (j, 'page_text_v1', 'fx', 'fx', 4, 'done', 'fixture', 's1989');
  create temp table fx (k text, prov uuid, out jsonb, ev uuid default gen_random_uuid()) on commit drop;
  insert into fx (k, prov, out) values
    ('a_heading', p, '{"title": "Graduate Diploma in Fixture Communications : How to apply - Uni", "headings": [{"level": 1, "text": "Graduate Diploma in Fixture Communications"}], "text": "How to apply", "codes": []}'),
    ('shared',    p, '{"title": "Bachelor of Fixture Shared Studies | Uni", "headings": [], "text": "Shared", "codes": []}'),
    ('nz_title',  z, '{"title": "Master of Fixture Overseas Practice | Uni", "headings": [], "text": "Overview", "codes": []}'),
    ('nz_partial', z, '{"title": "Bachelor of Fixture Overseas Arts with Honours | Uni", "headings": [], "text": "Overview", "codes": []}');
  insert into pipeline.evidence_artifacts (id, entity_id, evidence_type, source_url, storage_path, content_hash, metadata, captured_at)
  select f.ev, f.prov, 'html', 'https://uni.invalid/s1989/' || f.k, 'fx/' || f.k, 'sha-' || f.k, jsonb_build_object('provider_id', f.prov), now() from fx f;
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256, recorded_at)
  select f.ev, 'page_text_v1', 'fx', j, 'ok', f.out, 'sha-' || f.k, now() from fx f;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, fenced)
  select j, f.ev, 'page_text_v1', 'fx', 'new', 'done', true from fx f;

  select count(*) into n from security.d74_link_proofs_v1(p, 2027, 50) x
   where x.course_id = a and x.basis = 'exact_title' and x.evidence_id = (select ev from fx where k = 'a_heading');
  if n = 1 then raise notice 'PASS 1 a title-only university copy of an unlinked course is proposed and proved exact_title (main heading)'; else raise notice 'FAIL 1'; end if;
  select count(*) into n from security.d74_link_proofs_v1(p, 2027, 50) x where x.course_id in (c, d) and x.basis in ('exact_title', 'partial_title');
  if n = 0 then raise notice 'PASS 2 a title shared by two courses is never proposed'; else raise notice 'FAIL 2'; end if;
  select count(*) into n from security.d74_link_proofs_v1(z, 2027, 50) x
   where x.course_id = n1 and x.basis = 'exact_title' and x.evidence_id = (select ev from fx where k = 'nz_title');
  if n = 1 then raise notice 'PASS 3 the same outside Australia, with no code at all'; else raise notice 'FAIL 3'; end if;
  select count(*) into n from security.d74_link_proofs_v1(z, 2027, 50) x where x.course_id = n2 and x.basis = 'exact_title';
  if n = 0 then raise notice 'PASS 4 a longer (partial) title is not an exact title'; else raise notice 'FAIL 4'; end if;
  select count(*) into n from security.stored_copy_identity_v1(p, (select ev from fx where k = 'a_heading')) x where x.course_id = a and x.basis = 'exact_title';
  if n = 1 then raise notice 'PASS 5 the intake identity helper takes the exact main heading'; else raise notice 'FAIL 5'; end if;
  v := pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure);
  if v ~ 'p_field = ''intakes'' and not exists \(select from printed_code\) and t\.basis = ''exact_title''' and v ~ 'having count\(distinct course_id\) = 1'
    then raise notice 'PASS 6 intakes only, no printed code, exact title, and still one course or none'; else raise notice 'FAIL 6'; end if;
end $t$;
rollback;
