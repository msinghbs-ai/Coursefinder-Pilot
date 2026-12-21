-- CF-247 s2134 a course page rebind asks for the page text its exact-title proof needs, explains a read copy that proves nothing, and refuses an
-- empty address (COORD-S1 release 120 §1 and §2), rolled back. The shape is taken from the live store, none named: an active course whose title is
-- unique at its university, bound (not read) to an address whose newest stored copy belongs to that university and has signed (fenced) fields_v1
-- reads printing no code and no page_text_v1 read of any outcome (the release 120 §1 regression shape).
--   (1) empty address: NULL, blank and tab-only addresses are refused INVALID_INPUT (22023) by rebind_v2 and rebind_v1; binding and events unchanged;
--   (2) request: the rebind leaves identity empty, requests the copy's page_text_v1 read (one manifest naming the copy) and says to rebind again;
--   (3) in flight: a second rebind before the read lands sends nothing more (still one manifest) and reports the read in flight;
--   (4) exact title: the read lands (signed, fenced, same bytes) with the course's exact title as the level-1 heading; the rebind records
--       identity exact_title on that copy, read;
--   (5) partial title: the heading is the title less its last word: identity empty, no new request, the answer says the exact title is not shown;
--   (6) other page: a search page title and heading: identity empty, the answer names the page's title;
--   (7) shared title: another active course of the university takes the same title: identity empty, the answer says Layer 4.
-- A missing prerequisite fails the test (s2134-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c uuid; p uuid; url text; e uuid; ttl text; j uuid; r text; g pipeline.coverage_course_pages; g0 pipeline.coverage_course_pages;
        n_ev bigint; n_man int; o uuid; bad text; st text; msg text; cand record; ver text := 's2134-test-page-text';
begin
  for cand in
    select gg.course_id, gg.provider_id, gg.url, cc.canonical_title,
           (select x.id from pipeline.evidence_artifacts x where x.source_url = gg.url and x.storage_path is not null and x.content_hash is not null
             order by x.created_at desc limit 1) ev
      from pipeline.coverage_course_pages gg join catalogue.courses cc on cc.id = gg.course_id and cc.lifecycle_status = 'active'
     where gg.url is not null and gg.identity_basis is null and coalesce(gg.read_status, '') <> 'read'
       and length(regexp_replace(coalesce(cc.canonical_title, ''), '[^[:alnum:]]', '', 'g')) >= 12
       and cc.canonical_title ~ ' [[:alnum:]]+$'
     order by gg.bound_at desc nulls last limit 400  -- fixed: test sample size
  loop
    continue when cand.ev is null;
    continue when exists (select 1 from pipeline.reader_job_results x where x.evidence_id = cand.ev and x.route = 'page_text_v1');
    continue when pipeline.evidence_provider_v1((select entity_id from pipeline.evidence_artifacts where id = cand.ev),
                                                (select metadata from pipeline.evidence_artifacts where id = cand.ev), cand.ev) is distinct from cand.provider_id;
    continue when not exists (select 1 from pipeline.reader_job_results x join pipeline.evidence_artifacts y on y.id = x.evidence_id
                               where x.evidence_id = cand.ev and x.route = 'fields_v1' and x.status = 'ok' and x.evidence_sha256 = y.content_hash);
    continue when exists (select 1 from pipeline.reader_job_results x where x.evidence_id = cand.ev and x.route = 'fields_v1' and x.status = 'ok'
                           and (jsonb_array_length(case when jsonb_typeof(x.output -> 'cricos_codes') = 'array' then x.output -> 'cricos_codes' else '[]'::jsonb end) > 0
                                or nullif(btrim(coalesce(x.output ->> 'cricos', '')), '') is not null));
    continue when (select count(*) from catalogue.courses o2 where o2.provider_id = cand.provider_id and o2.lifecycle_status = 'active'
                    and lower(regexp_replace(o2.canonical_title, '[^[:alnum:]]', '', 'g')) = lower(regexp_replace(cand.canonical_title, '[^[:alnum:]]', '', 'g'))) <> 1;
    continue when exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = cand.course_id and l.field in ('official_url', 'course_url'));
    continue when exists (select 1 from pipeline.course_page_blocks b where b.course_id = cand.course_id and b.url = cand.url);
    continue when exists (select 1 from pipeline.reader_job_manifests m join pipeline.reader_jobs jj on jj.id = m.job_id
                           where m.route = 'page_text_v1' and jj.finished_at is null and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', cand.ev)));
    c := cand.course_id; p := cand.provider_id; url := cand.url; e := cand.ev; ttl := cand.canonical_title;
    exit;
  end loop;
  if c is null then raise exception 's2134-setup: no active course with a unique title bound (unread) to a stored copy with signed code-free fields_v1 reads and no page text'; end if;
  select * into g0 from pipeline.coverage_course_pages where course_id = c;

  -- (1) empty address
  select count(*) into n_ev from pipeline.admin_control_events where area = 'coverage' and action = 'rebind' and target = 'course: ' || c;
  foreach bad in array array[null, '', '   ', E'\t'] loop
    st := null;
    begin
      r := security.course_page_rebind_v2(c, bad, 'exact_title', 's2134 test');
    exception when others then get stacked diagnostics st = returned_sqlstate, msg = message_text;
    end;
    if st is distinct from '22023' or msg not like 'INVALID_INPUT:%' then raise exception '(1) rebind_v2 took an empty address (%): % % %', quote_nullable(bad), st, msg, r; end if;
    st := null;
    begin
      r := security.course_page_rebind_v1(c, bad, 'exact_title', 's2134 test');
    exception when others then get stacked diagnostics st = returned_sqlstate, msg = message_text;
    end;
    if st is distinct from '22023' or msg not like 'INVALID_INPUT:%' then raise exception '(1) rebind_v1 took an empty address (%): % % %', quote_nullable(bad), st, msg, r; end if;
  end loop;
  select * into g from pipeline.coverage_course_pages where course_id = c;
  if g.url is distinct from g0.url or g.status is distinct from g0.status or g.bound_at is distinct from g0.bound_at
     or (select count(*) from pipeline.admin_control_events where area = 'coverage' and action = 'rebind' and target = 'course: ' || c) <> n_ev then
    raise exception '(1) an empty address changed the binding or logged a rebind: %', to_jsonb(g); end if;

  -- (2) request
  r := security.course_page_rebind_v2(c, url, 'exact_title', 's2134 test');
  select * into g from pipeline.coverage_course_pages where course_id = c;
  select count(*), max(m.job_id::text)::uuid into n_man, j from pipeline.reader_job_manifests m
   where m.route = 'page_text_v1' and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', e));
  if g.identity_basis is not null or n_man <> 1 or r not like '%read requested 1, in flight 0%' or r not like '%rebind again once it is read%' then
    raise exception '(2) the page text read was not requested: % (manifests %, identity %)', r, n_man, g.identity_basis; end if;

  -- (3) in flight
  r := security.course_page_rebind_v2(c, url, 'exact_title', 's2134 test');
  if (select count(*) from pipeline.reader_job_manifests m where m.route = 'page_text_v1' and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', e))) <> 1
     or r not like '%read requested 0, in flight 1%' then
    raise exception '(3) a read in flight was sent again: %', r; end if;

  -- (4) exact title: the container claims the requested job and the read lands, signed and fenced, on the same bytes
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, items_done, state, requested_by, reason, created_at, finished_at)
  values (j, 'page_text_v1', ver, 's2134-test', 1, 1, 'done', 'ondemand-submit', 's2134 rolled-back test', now(), now());
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, recorded_at, evidence_sha256)
  select e, 'page_text_v1', ver, j, 'ok',
         jsonb_build_object('title', ttl || ' - s2134 university', 'headings', jsonb_build_array(jsonb_build_object('level', 1, 'text', ttl)), 'codes', '[]'::jsonb, 'text', ttl),
         now(), x.content_hash
    from pipeline.evidence_artifacts x where x.id = e;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, recorded_at, fenced)
  values (j, e, 'page_text_v1', ver, 'ok', 'done', now(), true);
  r := security.course_page_rebind_v2(c, url, 'exact_title', 's2134 test');
  select * into g from pipeline.coverage_course_pages where course_id = c;
  if g.identity_basis is distinct from 'exact_title' or g.evidence_id is distinct from e or g.read_status is distinct from 'read' or g.url is distinct from url then
    raise exception '(4) the exact unique title on the read copy did not prove identity: % %', r, to_jsonb(g); end if;

  -- (5) partial title
  update pipeline.coverage_course_pages set identity_basis = null, evidence_id = null, read_status = null, read_at = null where course_id = c;
  update pipeline.reader_job_results set output = jsonb_build_object('title', regexp_replace(ttl, ' [[:alnum:]]+$', '') || ' - s2134 university',
         'headings', jsonb_build_array(jsonb_build_object('level', 1, 'text', regexp_replace(ttl, ' [[:alnum:]]+$', ''))), 'codes', '[]'::jsonb)
   where evidence_id = e and route = 'page_text_v1' and reader_version = ver;
  r := security.course_page_rebind_v2(c, url, 'exact_title', 's2134 test');
  select * into g from pipeline.coverage_course_pages where course_id = c;
  if g.identity_basis is not null or r not like '%does not show this course''s exact title%'
     or (select count(*) from pipeline.reader_job_manifests m where m.route = 'page_text_v1' and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', e))) <> 1 then
    raise exception '(5) a partial title proved identity or asked again: % %', r, g.identity_basis; end if;

  -- (6) another page (a search page)
  update pipeline.reader_job_results set output = jsonb_build_object('title', 'Course search - s2134 university',
         'headings', jsonb_build_array(jsonb_build_object('level', 1, 'text', 'Find a course')), 'codes', '[]'::jsonb)
   where evidence_id = e and route = 'page_text_v1' and reader_version = ver;
  r := security.course_page_rebind_v2(c, url, 'exact_title', 's2134 test');
  select * into g from pipeline.coverage_course_pages where course_id = c;
  if g.identity_basis is not null or r not like '%title "Course search - s2134 university") does not show this course''s exact title%' then
    raise exception '(6) another page proved identity or was not named: % %', r, g.identity_basis; end if;

  -- (7) shared title: another active course of the university takes the same title
  select o2.id into o from catalogue.courses o2 where o2.provider_id = p and o2.lifecycle_status = 'active' and o2.id <> c
     and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = o2.id) limit 1;
  if o is null then raise exception 's2134-setup: no second active unlocked course at the university'; end if;
  update catalogue.courses set canonical_title = ttl where id = o;
  update pipeline.reader_job_results set output = jsonb_build_object('title', ttl || ' - s2134 university',
         'headings', jsonb_build_array(jsonb_build_object('level', 1, 'text', ttl)), 'codes', '[]'::jsonb)
   where evidence_id = e and route = 'page_text_v1' and reader_version = ver;
  r := security.course_page_rebind_v2(c, url, 'exact_title', 's2134 test');
  select * into g from pipeline.coverage_course_pages where course_id = c;
  if g.identity_basis is not null or r not like '%2 active courses of the university share it%Layer 4%' then
    raise exception '(7) a shared title proved identity or was not sent to Layer 4: % %', r, g.identity_basis; end if;

  raise exception 'CF-DBTEST-PASSED s2134 (7 cases)';
end $t$;
