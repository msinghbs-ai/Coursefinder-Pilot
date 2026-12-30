-- Guards: CF-247 s2327 Cycle-UpdateAllFields steps 1 to 3 (UPDATE-CYCLE-V743.md section 7, lines 7 and 8). Run after its own migration, then rolled back.
-- The university and its pages are picked at run time. No site and no container is called: a request leaves the database only on commit; each answer is made inside the test.
--   (A) off: nothing starts, looks or is handed over; no caller without the service role;
--   (B) due: nothing before its time, everything after it, a fee sooner in season, an award sooner near closing, a closed award at once, a later stored copy without a fetch;
--   (C) one run: same bytes and same text UNCHANGED; a changed page that proves the course NEW_COPY and bound; one that does not HELD with the old binding byte for byte; a failed capture and a moved
--       address HELD; a second run refused while one is open; no catalogue row changed;
--       a later plain copy beside a copy in use made with clicks is not taken, though it prints the course's code; one made with the same clicks is; a copy that lost the international view is HELD;
--   (D) the next year's address: proposed from a stored document of the university, never from another host, never fetched;
--   (E) the hand-over: changed lines only, once each.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; r jsonb; f text; v_p uuid; v_cs uuid[]; v_run uuid; k record; v_new uuid; v_was jsonb; v_live text; v_n integer; v_i integer; v_ms integer; v_aw uuid; v_crawls integer; v_id bigint; v_url text; v_def boolean; v_c timestamptz; v_way uuid[] := array[gen_random_uuid(), gen_random_uuid()];
begin
  -- (A)
  foreach f in array string_to_array('security.cycle_due_v1(uuid,text[],uuid[],timestamptz) security.cycle_look_start_v1(uuid,text[],uuid[],uuid,text) security.cycle_look_step_v1(uuid,integer) security.cycle_hand_over_v1(uuid)', ' ') loop
    if has_function_privilege('authenticated', f, 'execute') then raise exception '(A) % is open', f; end if; end loop;
  begin perform security.cycle_look_start_v1((select id from catalogue.providers limit 1), null, null, null, 'rolled-back test s2327'); raise exception '(A) it starts while it is off'; exception when sqlstate '22023' then if sqlerrm not like 'OFF:%' then raise; end if; end;
  begin perform security.cycle_look_step_v1(gen_random_uuid()); raise exception '(A) it looks while it is off'; exception when sqlstate '22023' then if sqlerrm not like 'OFF:%' then raise; end if; end;
  begin perform security.cycle_hand_over_v1(gen_random_uuid()); raise exception '(A) it hands over while it is off'; exception when sqlstate '22023' then if sqlerrm not like 'OFF:%' then raise; end if; end;
  update pipeline.platform_toolset_settings set value = '1' where toolset_key = 'pipeline' and key = 'cycle.update_on';

  -- the university with the most course pages that are read, prove their own course and are bound to one course only
  with g as materialized (select g.provider_id, g.course_id, g.url, g.evidence_id from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active' and c.open_to_international
                           join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.source_url = g.url and e.content_hash is not null and e.captured_at < now() - interval '3 days' and e.mime_type ~* 'html'
                          where g.status = 'bound' and g.read_status = 'read' and g.identity_basis = 'cricos_code'
                            and not exists (select 1 from pipeline.manual_locks l where l.entity_id = g.course_id) and not exists (select 1 from pipeline.course_page_blocks b where b.course_id = g.course_id)
                            and exists (select 1 from pipeline.reader_job_results q where q.evidence_id = e.id and q.route = 'page_text_v1' and q.status = 'ok' and q.evidence_sha256 = e.content_hash)
                            and exists (select 1 from pipeline.reader_job_results q where q.evidence_id = e.id and q.route = 'fields_v1' and q.status = 'ok' and q.evidence_sha256 = e.content_hash)),
  o as (select g.* from g where (select count(*) from pipeline.coverage_course_pages z where z.url = g.url and z.status = 'bound') = 1)
  select o.provider_id, (array_agg(o.course_id order by o.course_id))[1:200] into v_p, v_cs from o join catalogue.providers p on p.id = o.provider_id and p.lifecycle_status = 'active' group by 1 order by count(*) desc limit 1;
  -- of those, the pages without a later stored copy (live, many have one: they are looked at from the stored copy, which (B) and page 7 of (C) prove)
  v_cs := array(select g.course_id from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e on e.id = g.evidence_id where g.course_id = any (v_cs)
                  and not exists (select 1 from pipeline.evidence_artifacts x where lower(x.source_url) = lower(g.url) and x.source_url = g.url and x.captured_at > e.captured_at and x.storage_path is not null) order by g.course_id);
  if coalesce(cardinality(v_cs), 0) < 8 then raise exception 's2327 setup: % pages', cardinality(v_cs); end if;
  v_say := v_say || format('setup %s ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000));

  -- (B)
  if security.cycle_field_days_v1('fees', '2026-09-15 00:00+00') <> 7 or security.cycle_field_days_v1('fees', '2026-04-15 00:00+00') <> 30 or security.cycle_field_days_v1('award', '2026-04-15 00:00+00', '2026-05-01') <> 7
     or security.cycle_field_days_v1('award', '2026-04-15 00:00+00', '2026-09-01') <> 30 or security.cycle_field_days_v1('deadline', now()) <> 14 then raise exception '(B) the days'; end if;
  v_t0 := clock_timestamp();
  select count(*) into v_n from security.cycle_due_v1(v_p); v_ms := round(extract(epoch from clock_timestamp() - v_t0) * 1000);
  select count(*) into v_i from security.cycle_due_v1(v_p, null, null, now() + interval '3 years');
  if v_i < v_n or v_i = 0 then raise exception '(B) % due today and % in three years', v_n, v_i; end if;
  if exists (select 1 from security.cycle_due_v1(v_p, null, null, '2026-01-01') d where d.reason = 'TIME_PASSED') then raise exception '(B) due before its time'; end if;
  if exists (select 1 from security.cycle_due_v1(v_p) d where d.course_id is null and d.award_id is null and d.field <> 'aer') then raise exception '(B) a line without its course'; end if;
  v_say := v_say || format('due %s of %s lines in %s ms', v_n, v_i, v_ms);
  select s.id into v_aw from scholarship.scholarships s join pipeline.evidence_artifacts e on e.id = s.evidence_id and e.source_url ~* '^https://' and e.storage_path is not null
   where s.lifecycle_status = 'active' and s.publication_status = 'published' and s.application_close_date > current_date limit 1;
  if v_aw is null then raise exception '(B) setup: no open award'; end if;
  if exists (select 1 from scholarship.scholarships s cross join lateral security.cycle_due_v1(s.provider_id, array['award']) d where s.id = v_aw and d.award_id = v_aw and d.reason = 'CLOSED_SINCE') then raise exception '(B) an open award is closed'; end if;
  if not exists (select 1 from scholarship.scholarships s cross join lateral security.cycle_due_v1(s.provider_id, array['award'], null, s.application_close_date + interval '3 days') d where s.id = v_aw and d.award_id = v_aw and d.reason = 'CLOSED_SINCE') then raise exception '(B) a closed award is not due'; end if;

  -- (C) every page is due; the first eight of them are looked at
  update pipeline.platform_toolset_settings set value = '1' where toolset_key = 'pipeline' and key like 'cycle.days.%';
  v_cs := v_cs[1:8];
  select md5(string_agg(z.x, '|' order by z.x)) into v_live from (select to_jsonb(q)::text x from catalogue.course_fees q where q.course_id = any (v_cs) union all select to_jsonb(q)::text from catalogue.course_intakes q where q.course_id = any (v_cs)
    union all select to_jsonb(q)::text from catalogue.course_links q where q.course_id = any (v_cs) union all select to_jsonb(q)::text from catalogue.course_english_requirements q where q.course_id = any (v_cs) union all select to_jsonb(q)::text from catalogue.courses q where q.id = any (v_cs)) z;
  -- the seventh: its copy in use was made with clicks. A later plain copy is not taken (S1-Acceptance 30 Dec 2026 22:16), though the reader finds the course's own code on it; one made with the same clicks is
  select g.url, g.evidence_id into k from pipeline.coverage_course_pages g where g.course_id = v_cs[7];
  insert into pipeline.ondemand_crawls (id, provider_id, mapping_version, reservation_key, include_paths, page_limit, page_url, page_read, state, reason, requested_via, page_actions)
  select x, v_p, 0, 's2327-test:' || x, '{}'::text[], 1, k.url, 'firecrawl', 'done', 'rolled-back test s2327', 'course_cycle', '[{"type": "click", "selector": "#s2327-test"}]'::jsonb from unnest(v_way) x;
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(a, jsonb_build_object('id', gen_random_uuid(), 'evidence_group_key', null, 'capture_version', null, 'metadata', a.metadata || jsonb_build_object('crawl_id', v_way[1], 'read_via', 'firecrawl_scrape')))).* from pipeline.evidence_artifacts a where a.id = k.evidence_id returning id into v_new;
  insert into pipeline.reader_job_results select (jsonb_populate_record(q, jsonb_build_object('evidence_id', v_new))).* from pipeline.reader_job_results q where q.evidence_id = k.evidence_id and q.route in ('page_text_v1', 'fields_v1');
  update pipeline.coverage_course_pages g set evidence_id = v_new where g.course_id = v_cs[7]; k.evidence_id := v_new;
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(a, jsonb_build_object('id', gen_random_uuid(), 'content_hash', repeat('9', 64), 'captured_at', now() - interval '30 minutes', 'evidence_group_key', null, 'capture_version', null, 'valid_to', null, 'metadata', (a.metadata - 'crawl_id'::text) || '{"read_via": "direct_read"}'::jsonb))).*
    from pipeline.evidence_artifacts a where a.id = k.evidence_id returning id into v_new;
  insert into pipeline.reader_job_results select (jsonb_populate_record(q, jsonb_build_object('evidence_id', v_new, 'evidence_sha256', repeat('9', 64)))).* from pipeline.reader_job_results q where q.evidence_id = k.evidence_id and q.route = 'fields_v1';
  if security.cycle_copy_usable_v1(v_p, k.url, k.evidence_id, v_new) or not exists (select 1 from security.cycle_due_v1(v_p, array['links'], v_cs[7:7]) d where d.reason = 'TIME_PASSED' and d.newer_copy is null) then raise exception '(B) a plain copy is taken for one made with clicks'; end if;
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(a, jsonb_build_object('id', gen_random_uuid(), 'content_hash', repeat('7', 64), 'captured_at', now() - interval '1 hour', 'evidence_group_key', null, 'capture_version', null, 'valid_to', null, 'metadata', a.metadata || jsonb_build_object('crawl_id', v_way[2])))).* from pipeline.evidence_artifacts a where a.id = k.evidence_id returning id into v_new;
  if not exists (select 1 from security.cycle_due_v1(v_p, array['links'], v_cs[7:7]) d where d.reason = 'NEW_COPY_STORED' and d.newer_copy = v_new) then raise exception '(B) the later stored copy is not seen'; end if;
  select count(*) into v_crawls from pipeline.ondemand_crawls;
  v_c := clock_timestamp();
  r := security.cycle_look_start_v1(v_p, array['links', 'intakes', 'description'], v_cs, null, 'rolled-back test s2327'); v_run := (r->>'run')::uuid;
  v_say := v_say || format('call 1 %s ms', round(extract(epoch from clock_timestamp() - v_c) * 1000));
  if (select count(*) from pipeline.cycle_looks q where q.run_id = v_run and q.url_kind = 'page') <> 8 then raise exception '(C) the start: %', r; end if;
  if security.cycle_look_start_v1(v_p, null, v_cs, null, 'rolled-back test s2327')->>'why' is distinct from 'BUSY' then raise exception '(C) a second run started'; end if;
  perform security.cycle_look_settle_v1(q.id, 'HELD', 'test only: calendars are not part of (C)') from pipeline.cycle_looks q where q.run_id = v_run and q.url_kind = 'source';
  v_c := clock_timestamp();
  r := security.cycle_look_step_v1(v_run, 50);
  v_say := v_say || format('call 2 %s ms', round(extract(epoch from clock_timestamp() - v_c) * 1000));
  if (select count(*) from pipeline.cycle_looks q where q.run_id = v_run and q.state = 'asked') <> 7 or (select count(*) from pipeline.ondemand_crawls) <> v_crawls + 7 then
    raise exception '(C) the captures: % %', r, (select jsonb_agg(jsonb_build_object('s', q.state, 'o', q.outcome, 'w', q.why)) from pipeline.cycle_looks q where q.run_id = v_run and q.url_kind = 'page'); end if;
  v_c := clock_timestamp();
  perform security.cycle_look_step_v1(v_run, 50);
  v_say := v_say || format('call 3 %s ms', round(extract(epoch from clock_timestamp() - v_c) * 1000));
  if (select count(*) from pipeline.ondemand_crawls) <> v_crawls + 7 then raise exception '(C) a page was asked for twice'; end if;

  -- the answers: 1 same bytes, 2 same text, 3 changed and proves the course, 4 changed and proves nothing, 5 failed, 6 moved, 7 (stored copy) same text, 8 changed and shows no international view
  for k in select q.id, q.url, q.crawl_id, q.base_evidence_id, q.evidence_id, array_position(v_cs, g.course_id) i from pipeline.cycle_looks q join pipeline.coverage_course_pages g on g.url = q.url and g.course_id = any (v_cs) where q.run_id = v_run order by 6 loop
    if k.i = 5 then update pipeline.ondemand_crawls set state = 'failed', refused = 'test: no answer', finished_at = now() where id = k.crawl_id; continue; end if;
    if k.i <> 7 then
      update pipeline.ondemand_crawls set state = 'done', finished_at = now(), pages_stored = 1, redirected_to = case when k.i = 6 then k.url || '-moved' else k.url end where id = k.crawl_id;
      insert into pipeline.evidence_artifacts select (jsonb_populate_record(a, jsonb_build_object('id', gen_random_uuid(), 'content_hash', case when k.i = 1 then a.content_hash else repeat(k.i::text, 64) end, 'captured_at', now(), 'evidence_group_key', null, 'capture_version', null, 'valid_to', null,
        'source_url', case when k.i = 6 then k.url || '-moved' else k.url end, 'metadata', a.metadata || jsonb_build_object('crawl_id', k.crawl_id)))).* from pipeline.evidence_artifacts a where a.id = k.base_evidence_id returning id into v_new;
    else v_new := k.evidence_id; end if;
    if k.i in (2, 3, 4, 7, 8) then
      insert into pipeline.reader_job_results select (jsonb_populate_record(q, jsonb_build_object('evidence_id', v_new, 'evidence_sha256', repeat(k.i::text, 64), 'recorded_at', now(),
             'output', case when k.i in (2, 7) then q.output || jsonb_build_object('text', replace(q.output->>'text', ' ', E' \n ')) else q.output || jsonb_build_object('text', (q.output->>'text') || ' A new line on the page.') end))).*
        from pipeline.reader_job_results q join pipeline.evidence_artifacts b on b.id = k.base_evidence_id where q.evidence_id = k.base_evidence_id and q.route = 'page_text_v1' and q.status = 'ok' and q.evidence_sha256 = b.content_hash order by q.recorded_at desc limit 1;
    end if;
  end loop;
  select jsonb_agg(to_jsonb(g) order by g.course_id) into v_was from pipeline.coverage_course_pages g where g.course_id = any (array[v_cs[1], v_cs[2], v_cs[4], v_cs[5], v_cs[6], v_cs[7], v_cs[8]]);
  v_c := clock_timestamp();
  perform security.cycle_look_step_v1(v_run, 50);
  v_say := v_say || format('call 4 %s ms', round(extract(epoch from clock_timestamp() - v_c) * 1000));
  if (select string_agg(coalesce(q.outcome, q.state) || ':' || coalesce(split_part(q.why, ':', 1), ''), ' ' order by array_position(v_cs, g.course_id)) from pipeline.cycle_looks q join pipeline.coverage_course_pages g on g.url = q.url and g.course_id = any (v_cs) where q.run_id = v_run)
     is distinct from 'UNCHANGED:SAME_BYTES UNCHANGED:SAME_TEXT read:TEXT_CHANGED read:TEXT_CHANGED HELD:CAPTURE_FAILED HELD:ADDRESS_MOVED UNCHANGED:SAME_TEXT read:TEXT_CHANGED' then
    raise exception '(C) the first answers: %', (select jsonb_agg(jsonb_build_object('i', array_position(v_cs, g.course_id), 's', q.state, 'o', q.outcome, 'w', q.why)) from pipeline.cycle_looks q join pipeline.coverage_course_pages g on g.url = q.url and g.course_id = any (v_cs) where q.run_id = v_run); end if;
  -- the readings: 3 prints its own code, 4 prints none, 8 prints its own code in another view
  update pipeline.reader_job_results q set output = q.output || '{"international_view": true}'::jsonb from pipeline.cycle_looks l join pipeline.coverage_course_pages g on g.url = l.url and g.course_id = v_cs[8] where l.run_id = v_run and q.evidence_id = l.base_evidence_id and q.route = 'fields_v1';
  for k in select q.evidence_id, q.base_evidence_id, array_position(v_cs, g.course_id) i from pipeline.cycle_looks q join pipeline.coverage_course_pages g on g.url = q.url and g.course_id = any (v_cs) where q.run_id = v_run and q.state = 'read' loop
    insert into pipeline.reader_job_results select (jsonb_populate_record(q, jsonb_build_object('evidence_id', k.evidence_id, 'evidence_sha256', repeat(k.i::text, 64), 'recorded_at', now(), 'output', case k.i when 3 then q.output when 4 then q.output || '{"cricos": null, "cricos_codes": [], "cricos_label_list": [], "own_pair": null}'::jsonb else q.output || '{"international_view": false}'::jsonb end))).*
      from pipeline.reader_job_results q join pipeline.evidence_artifacts b on b.id = k.base_evidence_id where q.evidence_id = k.base_evidence_id and q.route = 'fields_v1' and q.status = 'ok' and q.evidence_sha256 = b.content_hash order by q.recorded_at desc limit 1;
  end loop;
  v_c := clock_timestamp();
  r := security.cycle_look_step_v1(v_run, 50);
  v_say := v_say || format('call 5 %s ms', round(extract(epoch from clock_timestamp() - v_c) * 1000));
  if r->>'open' = '0' then v_c := clock_timestamp(); r := security.cycle_look_step_v1(v_run, 50); v_say := v_say || format('last call %s ms', round(extract(epoch from clock_timestamp() - v_c) * 1000)); end if;
  if r->>'open' <> '0' or (select state from pipeline.cycle_look_runs where id = v_run) <> 'looked' then raise exception '(C) the run did not end: %', r; end if;
  if not exists (select 1 from pipeline.cycle_looks q join pipeline.coverage_course_pages g on g.course_id = v_cs[3] and g.url = q.url and g.evidence_id = q.evidence_id and g.identity_basis = 'cricos_code' where q.run_id = v_run and q.outcome = 'NEW_COPY') then
    raise exception '(C) the changed page is not bound: %', (select jsonb_agg(to_jsonb(q)) from pipeline.cycle_looks q where q.run_id = v_run and q.why like '%PROVED%'); end if;
  if not exists (select 1 from pipeline.cycle_due_lines t where t.run_id = v_run and t.course_id = v_cs[4] and t.look_outcome = 'HELD' and t.look_why like 'NEW_COPY_NOT_PROVED%') then raise exception '(C) the page that proves nothing was taken: %', (select jsonb_agg(t.look_why) from pipeline.cycle_due_lines t where t.run_id = v_run and t.course_id = v_cs[4]); end if;
  if not exists (select 1 from pipeline.cycle_due_lines t where t.run_id = v_run and t.course_id = v_cs[8] and t.look_outcome = 'HELD' and t.look_why like 'NEW_COPY_SHOWS_LESS: no international view%') then raise exception '(C) another view was taken: %', (select jsonb_agg(t.look_why) from pipeline.cycle_due_lines t where t.run_id = v_run and t.course_id = v_cs[8]); end if;
  if (select jsonb_agg(to_jsonb(g) order by g.course_id) from pipeline.coverage_course_pages g where g.course_id = any (array[v_cs[1], v_cs[2], v_cs[4], v_cs[5], v_cs[6], v_cs[7], v_cs[8]])) is distinct from v_was then raise exception '(C) a binding that should stay has changed'; end if;
  if exists (select 1 from pipeline.cycle_due_lines t where t.run_id = v_run and t.look_outcome is null) then raise exception '(C) a due line has no outcome'; end if;
  if not exists (select 1 from pipeline.cycle_address_proposals p where p.provider_id = v_p and p.found_in = 'redirect' and p.new_url like '%-moved') then raise exception '(C) the moved address is not proposed'; end if;
  if (select md5(string_agg(z.x, '|' order by z.x)) from (select to_jsonb(q)::text x from catalogue.course_fees q where q.course_id = any (v_cs) union all select to_jsonb(q)::text from catalogue.course_intakes q where q.course_id = any (v_cs)
    union all select to_jsonb(q)::text from catalogue.course_links q where q.course_id = any (v_cs) union all select to_jsonb(q)::text from catalogue.course_english_requirements q where q.course_id = any (v_cs) union all select to_jsonb(q)::text from catalogue.courses q where q.id = any (v_cs)) z) is distinct from v_live then
    raise exception '(C) a catalogue row changed'; end if;
  if exists (select 1 from security.cycle_due_v1(v_p, array['links'], v_cs[1:2])) then raise exception '(C) a page just looked at is due again'; end if;
  v_say := v_say || (r->'outcomes')::text;

  -- (D)
  if security.cycle_address_year_v1('https://a.example/files/2025-08/2026-fees.pdf') <> 2026 or security.cycle_address_year_v1('https://a.example/doc/1202655/x') is not null
     or security.cycle_address_shape_v1('https://a.example/0010/196426/HDR-2027-Fees.pdf') <> security.cycle_address_shape_v1('https://a.example/0010/2004411/HDR-2028-Fees.pdf')
     or security.cycle_address_shape_v1('https://a.example/2027/ug') = security.cycle_address_shape_v1('https://a.example/2028/pg') then raise exception '(D) the shape or the year of an address'; end if;
  select g.evidence_id, 'https://' || substring(g.url from '^https://([^/?#]+)') into v_new, v_url from pipeline.coverage_course_pages g where g.course_id = v_cs[1];
  insert into pipeline.cycle_look_runs (provider_id, reason, state) values (v_p, 'rolled-back test s2327', 'looked') returning id into v_run;
  insert into pipeline.cycle_looks (run_id, provider_id, url, url_kind, base_evidence_id) values (v_run, v_p, v_url || '/s2327-test/0010/1234567/2026-fees.pdf', 'source', v_new) returning id into v_id;
  perform security.cycle_next_address_v1(v_run);
  if (select q.next_address from pipeline.cycle_looks q where q.id = v_id) not in ('NOT_PUBLISHED_YET', 'NOT_LISTED') then raise exception '(D) an address nobody lists is proposed'; end if;
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(a, jsonb_build_object('id', gen_random_uuid(), 'entity_id', v_p, 'content_hash', md5(u) || md5(u), 'captured_at', now(), 'evidence_group_key', null, 'capture_version', null, 'valid_to', null, 'source_url', u))).*
    from pipeline.evidence_artifacts a cross join unnest(array[v_url || '/s2327-test/0010/7654321/2027-fees.pdf', 'https://another-host.example/s2327-test/0010/7654321/2027-fees.pdf', v_url || '/s2327-test/0010/7654321/2027-guide.pdf']) u where a.id = v_new;
  select count(*) into v_crawls from pipeline.ondemand_crawls;
  v_c := clock_timestamp(); perform security.cycle_next_address_v1(v_run); v_say := v_say || format('next address %s ms', round(extract(epoch from clock_timestamp() - v_c) * 1000));
  if (select q.next_address from pipeline.cycle_looks q where q.id = v_id) <> 'PROPOSED' or (select jsonb_agg(p.new_url) from pipeline.cycle_address_proposals p where p.look_id = v_id) <> jsonb_build_array(v_url || '/s2327-test/0010/7654321/2027-fees.pdf') then
    raise exception '(D) the proposals: %', (select jsonb_agg(p.new_url) from pipeline.cycle_address_proposals p where p.look_id = v_id); end if;
  if (select count(*) from pipeline.ondemand_crawls) <> v_crawls then raise exception '(D) a proposal was fetched'; end if;

  -- (E) the hand-over, with the read and compare standing in when s2326 is not live yet
  select t.run_id into v_run from pipeline.cycle_due_lines t where t.course_id = v_cs[3] limit 1;
  v_def := to_regprocedure('security.cycle_update_start_v1(uuid,jsonb,uuid,text)') is not null;
  if not v_def then
    if security.cycle_hand_over_v1(v_run)->>'why' is distinct from 'NO_READ_AND_COMPARE_YET' then raise exception '(E) handed over to nobody'; end if;
    execute $z$create function security.cycle_update_start_v1(p_provider uuid, p_due jsonb, p_actor uuid, p_reason text) returns jsonb language sql set search_path to '' as $q$ select jsonb_build_object('started', true, 'run', gen_random_uuid(), 'got', p_due) $q$ $z$;
    r := security.cycle_hand_over_v1(v_run);
    if r #> '{started,got}' <> jsonb_build_array(jsonb_build_object('course', v_cs[3], 'fields', (select jsonb_agg(distinct t.field) from pipeline.cycle_due_lines t where t.run_id = v_run and t.course_id = v_cs[3] and t.look_outcome = 'NEW_COPY'), 'reason', 'TIME_PASSED')) then raise exception '(E) what was handed over: %', r; end if;
  else
    update pipeline.admit_now_units set state = 'done', finished_at = now() where state in ('queued', 'running');  -- test only: rolled back
    r := security.cycle_hand_over_v1(v_run);
    -- the joint run: each line handed over has its outcome row, by the update run's id, and the units are made
    if jsonb_array_length(coalesce(r #> '{started,units}', '[]'::jsonb)) < 1 or jsonb_array_length(coalesce(r #> '{started,refused}', '[]'::jsonb)) <> 0
       or exists (select 1 from pipeline.cycle_due_lines t where t.run_id = v_run and t.handed_at is not null and not exists (select 1 from pipeline.cycle_outcomes o where o.run_id = t.update_run_id and o.entity_id = t.course_id and o.field = t.field and o.due_reason = t.reason)) then
      raise exception '(E) the joint run: %', r; end if;
    v_say := v_say || format('joint run: %s lines, %s units', r->>'handed', jsonb_array_length(r #> '{started,units}'));
  end if;
  if (r->>'handed')::integer < 1 or exists (select 1 from pipeline.cycle_due_lines t where t.run_id = v_run and t.handed_at is not null and t.look_outcome <> 'NEW_COPY') then raise exception '(E) the hand-over: %', r; end if;
  if security.cycle_hand_over_v1(v_run)->>'why' is distinct from 'NOTHING_CHANGED' then raise exception '(E) handed over twice'; end if;
  raise exception 'CF-DBTEST-PASSED: s2327 %; % ms after the setup', array_to_string(v_say, '; '), round(extract(epoch from clock_timestamp() - v_t0) * 1000);
end $t$;
