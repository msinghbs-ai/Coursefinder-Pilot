-- CF-247 s2144 the course page check decides a page that prints this course's own code, and no other, before the address sibling rule (COORD-S1
-- release 120 §3; Sydney 083633B and 093857C), rolled back. The Sydney shape is planted inside the test from live rows, none named: two active
-- courses c and o of one university at the same study level, and a stored copy of that university (copied from one of its own) at an address on
-- its own host whose last segment starts with o's title (so the check names o as the address's course: sibling), with a fields_v1 read of the
-- copy's bytes that prints c's code only.
--   (0) before the read prints anything, the check refuses c at the address as sibling (the planted shape is the release's);
--   (1) with the read printing c's code only, the check passes with rule printed_own_code, the sibling still named;
--   (2) with the read printing o's code as well, the check does not pass printed_own_code (decided as before).
-- s2147 (QA HOLD #2482 04:20:52, wrong-value): (3) [null] and (4) [c's code, null] do not pass printed_own_code; (5) [c's code] passes again (the
-- positive kept); (6) a newer read of the same copy that omits cricos_codes makes the older [c's code] read stand down: no printed_own_code.
-- A missing prerequisite fails the test (s2144-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare cand record; c uuid; ccode text; ocode text; u text; e uuid; src record; res record; r jsonb; tries int := 0;
begin
  for cand in
    select co.id c_id, co.course_code c_code, oo.course_code o_code, co.provider_id,
           replace(security.course_title_key(oo.canonical_title), ' ', '-') o_slug
      from catalogue.courses co
      join catalogue.courses oo on oo.provider_id = co.provider_id and oo.id <> co.id and oo.lifecycle_status = 'active'
                               and oo.study_level_id is not distinct from co.study_level_id and oo.course_code ~ '^[0-9]{6}[A-Za-z]$'
                               and security.course_title_key(oo.canonical_title) <> security.course_title_key(co.canonical_title)
                               and length(security.course_title_key(oo.canonical_title)) between 12 and 80
     where co.lifecycle_status = 'active' and co.course_code ~ '^[0-9]{6}[A-Za-z]$'
       and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = co.id)
       and exists (select 1 from catalogue.course_identifiers i where i.course_id = co.id)
     order by co.provider_id, co.id
     limit 40  -- fixed: test sample size
  loop
    -- a stored copy of the university on its own host, with an ok fields_v1 read of its bytes
    select e.* into src from pipeline.evidence_artifacts e
     where (e.entity_id = cand.provider_id or e.metadata ->> 'provider_id' = cand.provider_id::text) and e.storage_path is not null
       and e.source_url ~ '^https?://[^/]+/' and (e.valid_to is null or e.valid_to > now())
       and exists (select 1 from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok'
                     and r.evidence_sha256 = e.content_hash and jsonb_typeof(r.output -> 'cricos_codes') = 'array')
     limit 1;
    continue when src.id is null;
    tries := tries + 1;
    u := substring(src.source_url from '^(https?://[^/]+)') || '/s2144-test/' || cand.o_slug || '-zzqzq';
    r := security.course_page_check_v1(cand.c_id, u, null, 'cricos_code');
    if r ->> 'rule' = 'sibling' then c := cand.c_id; ccode := cand.c_code; ocode := cand.o_code; exit; end if;
  end loop;
  if c is null then raise exception 's2144-setup: no pair of courses whose planted address the check refuses as sibling (% tried)', tries; end if;
  -- (0) the planted shape
  if r ->> 'verdict' is distinct from 'refuse' then raise exception 's2144-setup: the planted address is not refused: %', left(r::text, 400); end if;
  -- the copy at the address, the university's, and its read of the same bytes printing c's code only
  e := gen_random_uuid();
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(null::pipeline.evidence_artifacts,
    to_jsonb(src) || jsonb_build_object('id', e, 'source_url', u, 'entity_id', src.metadata ->> 'provider_id', 'valid_to', null))).*;
  if (select entity_id from pipeline.evidence_artifacts where id = e) is null then
    update pipeline.evidence_artifacts set entity_id = (select provider_id from catalogue.courses where id = c) where id = e; end if;
  select r.* into res from pipeline.reader_job_results r
   where r.evidence_id = src.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = src.content_hash and jsonb_typeof(r.output -> 'cricos_codes') = 'array'
   order by r.recorded_at desc limit 1;
  insert into pipeline.reader_job_results select (jsonb_populate_record(null::pipeline.reader_job_results,
    to_jsonb(res) || jsonb_build_object('evidence_id', e, 'recorded_at', now(), 'output', res.output || jsonb_build_object('cricos_codes', jsonb_build_array(ccode), 'cricos', ccode)))).*;
  -- (1)
  r := security.course_page_check_v1(c, u, null, 'cricos_code');
  if r ->> 'verdict' is distinct from 'pass' or r ->> 'rule' is distinct from 'printed_own_code' then
    raise exception '(1) a page printing only this course''s own code was not passed printed_own_code: %', left(r::text, 700); end if;
  if r -> 'checks' -> 'printed_own' is distinct from 'true'::jsonb or r -> 'checks' ->> 'other_course' is null then
    raise exception '(1) the detail does not record printed_own with the sibling: %', left(r::text, 500); end if;
  -- (2) the page prints o's code as well
  update pipeline.reader_job_results x set output = jsonb_set(x.output, '{cricos_codes}', jsonb_build_array(ccode, ocode))
   where x.evidence_id = e and x.route = 'fields_v1';
  r := security.course_page_check_v1(c, u, null, 'cricos_code');
  if r ->> 'rule' = 'printed_own_code' then raise exception '(2) a page printing another code as well passed printed_own_code: %', left(r::text, 500); end if;
  -- (3) and (4): a null element is no proof
  update pipeline.reader_job_results x set output = jsonb_set(x.output, '{cricos_codes}', '[null]'::jsonb) where x.evidence_id = e and x.route = 'fields_v1';
  r := security.course_page_check_v1(c, u, null, 'cricos_code');
  if r ->> 'rule' = 'printed_own_code' then raise exception '(3) [null] passed printed_own_code: %', left(r::text, 500); end if;
  update pipeline.reader_job_results x set output = jsonb_set(x.output, '{cricos_codes}', jsonb_build_array(ccode, null)) where x.evidence_id = e and x.route = 'fields_v1';
  r := security.course_page_check_v1(c, u, null, 'cricos_code');
  if r ->> 'rule' = 'printed_own_code' then raise exception '(4) [own, null] passed printed_own_code: %', left(r::text, 500); end if;
  -- (5) the positive kept
  update pipeline.reader_job_results x set output = jsonb_set(x.output, '{cricos_codes}', jsonb_build_array(ccode)) where x.evidence_id = e and x.route = 'fields_v1';
  r := security.course_page_check_v1(c, u, null, 'cricos_code');
  if r ->> 'rule' is distinct from 'printed_own_code' then raise exception '(5) [own] no longer passes: %', left(r::text, 500); end if;
  -- (6) a newer read of the same bytes without cricos_codes: the older own-code read does not stand in
  insert into pipeline.reader_job_results select (jsonb_populate_record(null::pipeline.reader_job_results,
    to_jsonb(res) || jsonb_build_object('evidence_id', e, 'reader_version', coalesce(res.reader_version, '') || '-s2147-newer',
      'recorded_at', now() + interval '1 second', 'output', res.output - 'cricos_codes' - 'cricos'))).*;
  r := security.course_page_check_v1(c, u, null, 'cricos_code');
  if r ->> 'rule' = 'printed_own_code' then raise exception '(6) an older own-code read passed though the newest read prints no codes: %', left(r::text, 500); end if;
  raise exception 'CF-DBTEST-PASSED s2144 (course %, % tried; with another code: % / %; s2147 cases 3 to 6 held)', c, tries, r ->> 'verdict', r ->> 'rule';
end $t$;
