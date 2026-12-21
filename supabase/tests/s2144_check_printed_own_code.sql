-- CF-247 s2144 the course page check decides a page that prints this course's own code, and no other, before the address sibling rule (COORD-S1
-- release 120 §3), rolled back. The shape is taken from the live store, none named (Sydney 083633B is one): an active course with a registry
-- code, an open stored copy owned by its university at an address whose newest signed (fenced) fields_v1 read prints exactly that code, the
-- address naming another course of the university (the check's other_course is set), and the course not bound at that address (reads of the
-- last three days, so the search stays inside the time limit).
--   (1) the check passes with rule printed_own_code, the sibling still named in its detail (decided before the sibling rule);
--   (2) with the newest read printing another active course's code as well, the check does not pass printed_own_code (decided as before).
-- A missing prerequisite fails the test (s2144-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare cand record; c uuid; u text; e uuid; j uuid; r jsonb; other text; tries int := 0;
begin
  for cand in
    select co.id course_id, e.source_url url, e.id evidence_id, rr.job_id, rr.recorded_at, rr.reader_version
      from (select r.evidence_id, r.job_id, r.reader_version, r.evidence_sha256, r.output -> 'cricos_codes' codes, r.recorded_at
              from pipeline.reader_job_results r
             where r.route = 'fields_v1' and r.status = 'ok' and r.recorded_at > now() - interval '3 days'
               and jsonb_typeof(r.output -> 'cricos_codes') = 'array' and jsonb_array_length(r.output -> 'cricos_codes') = 1) rr
      join pipeline.evidence_artifacts e on e.id = rr.evidence_id and e.content_hash = rr.evidence_sha256 and e.storage_path is not null
                                         and (e.valid_to is null or e.valid_to > now()) and e.source_url ~ '^https?://'
      join catalogue.courses co on co.course_code = upper(rr.codes ->> 0) and co.lifecycle_status = 'active'
                               and co.provider_id = pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)
     where position(lower(co.course_code) in lower(e.source_url)) = 0
       and not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = co.id and g.url = e.source_url)
       and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = co.id)
     limit 150  -- fixed: test sample size
  loop
    -- the read is signed (fenced) and is the newest signed read at the address (the one the check takes)
    continue when not exists (select 1 from pipeline.reader_job_items i where i.evidence_id = cand.evidence_id and i.route = 'fields_v1'
                                and i.result_reader_version = cand.reader_version and i.fenced and i.job_id = cand.job_id);
    continue when exists (select 1 from pipeline.evidence_artifacts e2 join pipeline.reader_job_results r2 on r2.evidence_id = e2.id
                           where e2.source_url = cand.url and r2.route = 'fields_v1' and r2.status = 'ok' and r2.recorded_at > cand.recorded_at
                             and jsonb_typeof(r2.output -> 'cricos_codes') = 'array');
    tries := tries + 1;
    exit when tries > 40;  -- fixed: at most 40 checks
    r := security.course_page_check_v1(cand.course_id, cand.url, null, 'cricos_code');
    if r -> 'detail' ->> 'other_course' is not null then c := cand.course_id; u := cand.url; e := cand.evidence_id; j := cand.job_id; exit; end if;
  end loop;
  if c is null then raise exception 's2144-setup: no copy printing only its course''s own code at an address naming another course (% tried)', tries; end if;
  -- (1)
  if r ->> 'verdict' is distinct from 'pass' or r ->> 'rule' is distinct from 'printed_own_code' then
    raise exception '(1) a page printing only this course''s own code was not passed printed_own_code: %', left(r::text, 700); end if;
  if r -> 'detail' -> 'printed_own' is distinct from 'true'::jsonb then raise exception '(1) the detail does not record printed_own: %', left(r::text, 400); end if;
  -- (2) the newest read prints another active course's code as well
  select o.course_code into other from catalogue.courses o
   where o.lifecycle_status = 'active' and o.id <> c and o.course_code ~ '^[0-9]{6}[A-Za-z]$'
     and o.provider_id = (select provider_id from catalogue.courses where id = c) limit 1;
  if other is null then raise exception 's2144-setup: no other active course code at the university'; end if;
  update pipeline.reader_job_results x set output = jsonb_set(x.output, '{cricos_codes}', (x.output -> 'cricos_codes') || to_jsonb(other))
   where x.evidence_id = e and x.job_id = j and x.route = 'fields_v1';
  r := security.course_page_check_v1(c, u, null, 'cricos_code');
  if r ->> 'rule' = 'printed_own_code' then raise exception '(2) a page printing another code as well passed printed_own_code: %', left(r::text, 500); end if;
  raise exception 'CF-DBTEST-PASSED s2144 (course %, copy %, % tried; with another code: % / %)', c, e, tries, r ->> 'verdict', r ->> 'rule';
end $t$;
