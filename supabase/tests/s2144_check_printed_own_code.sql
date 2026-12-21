-- CF-247 s2144 the course page check decides a page that prints this course's own code, and no other, before the address sibling rule (COORD-S1
-- release 120 §3; Sydney 083633B and 093857C), rolled back. The shape is taken from the live store, none named: a course s bound at an address
-- with a stored copy that has a fields_v1 read of its bytes, and another active course c of the same university, not bound at that address and
-- whose code the address does not carry, for which the check names s as the address's course (other_course). Inside the test the copy is the
-- university's and its newest read prints c's code only (the Sydney shape).
--   (1) the check for c at the address passes with rule printed_own_code, the sibling still named (decided before the sibling rule);
--   (2) with the read printing s's code as well, the check does not pass printed_own_code (decided as before).
-- A missing prerequisite fails the test (s2144-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare cand record; c uuid; scode text; ccode text; u text; e uuid; rid record; r jsonb; tries int := 0;
begin
  for cand in
    select g.course_id s_id, so.course_code s_code, g.url, g.evidence_id, g.provider_id, oc.id c_id, oc.course_code c_code
      from pipeline.coverage_course_pages g
      join catalogue.courses so on so.id = g.course_id and so.lifecycle_status = 'active' and so.course_code ~ '^[0-9]{6}[A-Za-z]$'
      join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.storage_path is not null and (e.valid_to is null or e.valid_to > now())
      cross join lateral (select o.id, o.course_code from catalogue.courses o
                           where o.provider_id = g.provider_id and o.id <> g.course_id and o.lifecycle_status = 'active' and o.course_code ~ '^[0-9]{6}[A-Za-z]$'
                             and position(lower(o.course_code) in lower(g.url)) = 0
                             and not exists (select 1 from pipeline.coverage_course_pages g2 where g2.course_id = o.id and g2.url = g.url)
                             and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = o.id)
                           order by o.id limit 1) oc
     where g.status = 'bound' and g.url ~ '^https?://' and position(lower(so.course_code) in lower(g.url)) = 0
       and exists (select 1 from pipeline.reader_job_results r where r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok'
                     and r.evidence_sha256 = e.content_hash and jsonb_typeof(r.output -> 'cricos_codes') = 'array')
     limit 40  -- fixed: test sample size
  loop
    tries := tries + 1;
    r := security.course_page_check_v1(cand.c_id, cand.url, null, 'cricos_code');
    if r -> 'detail' ->> 'other_course' is not null and r ->> 'verdict' = 'refuse' then
      c := cand.c_id; ccode := cand.c_code; scode := cand.s_code; u := cand.url; e := cand.evidence_id;
      -- the copy is the university's, and every other copy at the address is closed for the test (the newest read is this one)
      update pipeline.evidence_artifacts set entity_id = cand.provider_id where id = e;
      update pipeline.evidence_artifacts set valid_to = now() - interval '1 minute' where source_url = u and id <> e and (valid_to is null or valid_to > now());
      exit;
    end if;
  end loop;
  if c is null then raise exception 's2144-setup: no address bound to one course whose check for another course of the university names the sibling (% tried)', tries; end if;
  select r.evidence_id, r.route, r.reader_version into rid from pipeline.reader_job_results r
   where r.evidence_id = e and r.route = 'fields_v1' and r.status = 'ok' and jsonb_typeof(r.output -> 'cricos_codes') = 'array'
   order by r.recorded_at desc limit 1;
  -- (1) the page prints c's code only
  update pipeline.reader_job_results x set output = jsonb_set(x.output, '{cricos_codes}', jsonb_build_array(ccode)) || jsonb_build_object('cricos', ccode)
   where x.evidence_id = rid.evidence_id and x.route = rid.route and x.reader_version = rid.reader_version;
  r := security.course_page_check_v1(c, u, null, 'cricos_code');
  if r ->> 'verdict' is distinct from 'pass' or r ->> 'rule' is distinct from 'printed_own_code' then
    raise exception '(1) a page printing only this course''s own code was not passed printed_own_code: %', left(r::text, 700); end if;
  if r -> 'detail' -> 'printed_own' is distinct from 'true'::jsonb or r -> 'detail' ->> 'other_course' is null then
    raise exception '(1) the detail does not record printed_own with the sibling: %', left(r::text, 500); end if;
  -- (2) the page prints the bound course's code as well
  update pipeline.reader_job_results x set output = jsonb_set(x.output, '{cricos_codes}', jsonb_build_array(ccode, scode))
   where x.evidence_id = rid.evidence_id and x.route = rid.route and x.reader_version = rid.reader_version;
  r := security.course_page_check_v1(c, u, null, 'cricos_code');
  if r ->> 'rule' = 'printed_own_code' then raise exception '(2) a page printing another code as well passed printed_own_code: %', left(r::text, 500); end if;
  raise exception 'CF-DBTEST-PASSED s2144 (course %, address %, % tried; with another code: % / %)', c, u, tries, r ->> 'verdict', r ->> 'rule';
end $t$;
