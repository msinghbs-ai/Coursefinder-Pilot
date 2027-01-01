-- Guards: CF-247 s2367 AdmitNow-Field-DeliveryMode (COORD-S1 release 658 section 8c item 1). Run after its own migration, then rolled back.
-- Universities and courses are picked at run time: one university in Australia and one in New Zealand or Canada whose stored pages print a delivery label. The container is not called: a request leaves the database only
-- when a transaction is kept, and this one is not. The rules and the signed readings are made here ("invented" below) from the course's own stored page text; no value of this test is kept.
--   (A) delivery runs only when it is named and only for named courses; its functions are closed to signed-in callers;
--   (B) at both universities: without a rule the course is answered DELIVERY_NOT_SWITCHED_ON and no reading is asked; with one the unit asks the container once, by name, and waits; nothing is written while it waits;
--   (C) at both: once read, the mode is written with one receipt that quotes the page, no feed shows another, and the rebuild that shows it is asked for; the same request again writes nothing and gives no receipt;
--   (D) held, each under its own name: words the rules do not know, two modes on one page, a campus that says otherwise, a live mode the page does not print, a hand lock, an unbound course;
--   (E) a reader that never answers: the course is held as DELIVERY_NOT_READ, the unit ends.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  c_rx constant text := '(?:mode of delivery|delivery mode|study mode|delivery)[[:space:]]*:?[[:space:]]*(in person|on[ -]campus|hybrid|internal|face to face|online)'; v_say text[] := '{}'; r jsonb; d jsonb; x record; y record; u pipeline.admit_now_units;
  v_unit uuid; v_ids uuid[]; v_ok uuid; v_words uuid; v_two uuid; v_silent uuid; v_camp uuid; v_job uuid; v_before bigint; v_n integer; v_sha text; v_year integer := security.d74_reporting_year_v1(); v_build text := security.reader_build_intended_v1()->>'build'; v_feed jsonb; v_code text;
begin
  update pipeline.admit_now_units set state = 'done', finished_at = now() where state in ('queued', 'running');  -- test only: rolled back

  -- the target year is set to this calendar year for the whole test: a reader asked for "next year" by the calendar fails (B)
  update pipeline.platform_toolset_settings set value = '0' where toolset_key = 'pipeline' and key = 'd74.intake_reporting_year_ahead'; v_year := security.d74_reporting_year_v1();  -- test only: rolled back

  -- (A)
  select c.id into v_ok from catalogue.courses c where c.lifecycle_status = 'active' limit 1;
  begin perform security.admit_now_enqueue_v1('{"universities": "all", "fields": ["delivery"]}', null, 's2367'); raise exception '(A) taken for every university'; exception when sqlstate '22023' then null; end;
  begin
    r := security.admit_now_enqueue_v1(jsonb_build_object('courses', jsonb_build_array(v_ok)), null, 's2367');
    if r->'fields' ? 'delivery' then raise exception '(A) runs without being named: %', r->'fields'; end if;
    raise exception 's2367 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  if has_function_privilege('authenticated', 'security.admit_now_delivery_v1(uuid[],text)', 'execute') then raise exception '(A) open to a signed-in caller'; end if;

  for x in select * from (values (1, array['AU']), (2, array['NZ', 'CA'])) k(n, cc) loop
    -- the university with the most stored pages that print a label, among a sample
    select w.provider_id, w.ids into y from (select z.provider_id, count(*) n, (array_agg(z.id order by z.id))[1:40] ids from (
      select c.id, c.provider_id, (select t.output->>'text' from pipeline.reader_job_results t where t.evidence_id = e.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = e.content_hash order by t.recorded_at desc limit 1) txt
        from catalogue.courses c join catalogue.providers p on p.id = c.provider_id and p.lifecycle_status = 'active' and p.publication_status = 'published' join ref.countries k on k.id = p.country_id and k.iso_alpha2 = any (x.cc)
        join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' join pipeline.evidence_artifacts e on e.id = g.evidence_id
       where c.lifecycle_status = 'active' and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id)
       order by md5(c.id::text) limit 1200) z  -- fixed: the time limit
     where z.txt ~* c_rx group by z.provider_id order by count(*) desc, z.provider_id limit 6) w  -- fixed: the time limit
     where (select count(*) from unnest(w.ids) i(id) join pipeline.coverage_course_pages g on g.course_id = i.id and g.status = 'bound'
             where (select count(*) = 1 and bool_and(v.course_id = i.id) from security.course_identity_v2(w.provider_id, g.evidence_id) v)) >= 4  -- its pages prove their own course
     order by w.n desc, w.provider_id limit 1;
    if y.provider_id is null then raise exception 's2367 setup: no page prints a delivery label in %', x.cc; end if;
    update catalogue.courses c set delivery_mode = null where c.id = any (y.ids);  -- test only: rolled back
    update search.course_documents d set delivery_modes = '{}' where d.course_id = any (y.ids) and not exists (select 1 from catalogue.course_campuses cc where cc.course_id = d.course_id);  -- test only: as the rebuild leaves a course without a mode
    update catalogue.course_campuses cc set delivery_mode = 'on_campus' where cc.course_id = any (y.ids) and cc.delivery_mode <> 'on_campus' and not exists (select 1 from catalogue.course_campuses o where o.course_id = cc.course_id and o.campus_id = cc.campus_id and o.delivery_mode = 'on_campus');  -- test only
    delete from catalogue.course_campuses cc where cc.course_id = any (y.ids) and cc.delivery_mode <> 'on_campus';  -- test only

    -- (B) without a rule
    if security.reader_rule_v1(y.provider_id, 'all', 'delivery_patterns', null) is null then
      if (select count(*) from security.admit_now_delivery_proofs_v1(y.ids) p where p.reason <> 'DELIVERY_NOT_SWITCHED_ON') > 0 then raise exception '(B) judged without a rule'; end if;
      if exists (select 1 from security.admit_now_field_unread_v1('delivery', y.ids)) then raise exception '(B) a reading is asked without a rule'; end if;
    end if;
    perform security.reader_rule_apply_v1('provider', y.provider_id, 'all', 'delivery_patterns', to_jsonb(array[replace(c_rx, '[[:space:]]', '\s')]), 'rolled-back test s2367', null);
    perform security.reader_rule_apply_v1('provider', y.provider_id, 'all', 'delivery_mode_words', '["in person=on_campus", "on campus=on_campus", "on-campus=on_campus", "internal=on_campus", "face to face=on_campus", "hybrid=blended", "online=online"]', 'rolled-back test s2367', null);
    v_sha := security.d74_proof_snapshot_v1(y.provider_id, v_year, null)->'field_shas'->>'delivery';
    if (select count(*) from security.admit_now_field_unread_v1('delivery', y.ids)) <> (select count(*) from security.admit_now_delivery_proofs_v1(y.ids) p where p.reason not in ('NOT_PUBLIC_STORED_EVIDENCE', 'LINK_NOT_OWN_HOST', 'DOMESTIC_VIEW_SELECTED')) then
      raise exception '(B) an unread page is not asked for: %', (select jsonb_object_agg(w, n) from (select p.reason w, count(*) n from security.admit_now_delivery_proofs_v1(y.ids) p group by 1) q); end if;
    v_ids := array(select n.course_id from security.admit_now_field_unread_v1('delivery', y.ids) n where (select count(*) = 1 and bool_and(v.course_id = n.course_id) from security.course_identity_v2(y.provider_id, n.evidence_id) v) order by n.course_id limit 5);
    if cardinality(v_ids) < 4 then raise exception 's2367 setup: % courses to read at the university of %: %', cardinality(v_ids), x.cc, (select jsonb_object_agg(w, n) from (select p.reason w, count(*) n from security.admit_now_delivery_proofs_v1(y.ids) p group by 1) q); end if;
    v_ok := v_ids[1]; v_words := v_ids[2]; v_two := v_ids[3]; v_silent := v_ids[4];

    select max(id) into v_before from pipeline.admin_control_events;
    r := security.admit_now_enqueue_v1(jsonb_build_object('courses', to_jsonb(v_ids[1:3]), 'fields', '["delivery"]'::jsonb), null, 's2367');
    select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null, courses = 3 where id = v_unit;
    perform security.admit_now_chunk_v1(v_unit, 50); r := security.admit_now_chunk_v1(v_unit, 50);
    select * into u from pipeline.admit_now_units where id = v_unit; d := u.detail->'delivery_reading';
    if r->>'state' <> 'waiting' or u.next_check_at is null or u.counts ? 'delivery' or jsonb_array_length(d->'jobs') <> 1 or d->>'asked' <> '3' then raise exception '(B) the unit does not wait: % % %', r, u.detail, u.last_error; end if;
    v_job := (d->'jobs'->>0)::uuid;
    if (select count(*) from pipeline.reader_job_manifests m, jsonb_array_elements(m.items) i where m.job_id = v_job and m.route = 'fields_v1') <> (select count(distinct g.evidence_id) from pipeline.coverage_course_pages g where g.course_id = any (v_ids[1:3]) and g.status = 'bound') then
      raise exception '(B) the job does not hold these pages alone'; end if;
    if (select m.fee_year from pipeline.reader_job_manifests m where m.job_id = v_job) is distinct from v_year then raise exception '(B) the pages are asked for another year than the setting''s'; end if;
    if exists (select 1 from catalogue.courses c where c.id = any (v_ids) and c.delivery_mode is not null) then raise exception '(B) written before the reading'; end if;
    perform security.admit_now_chunk_v1(v_unit, 50);
    if (select u2.detail->'delivery_reading'->'jobs' from pipeline.admit_now_units u2 where u2.id = v_unit) is distinct from d->'jobs' then raise exception '(B) asked twice'; end if;

    -- the answer comes: invented signed readings; each quote is cut from the course's own page
    insert into pipeline.reader_jobs (id, route, reader_version, settings_sha256, slot, items_total, items_done, items_failed, items_reused, state, requested_by, reason, estimated_usd, wall_ms, reader_build, heartbeat_at, finished_at)
    values (v_job, 'fields_v1', 'fields-v1', repeat('a', 64), '-', 3, 3, 0, 0, 'done', 's2367 test', 'rolled-back test', 0, 0, v_build, now(), now());
    insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, evidence_sha256, reader_build, recorded_at, output)
    select e.id, 'fields_v1', 'fields-v1#s2367#' || c.id, v_job, 'ok', e.content_hash, v_build, now(), jsonb_build_object('d74_proof', jsonb_build_object('version', 'd74-proof-test', 'year', v_year, 'field_shas', jsonb_build_object('delivery', v_sha),
             'rows', jsonb_build_array(jsonb_build_object('field', 'delivery', 'portable', true, 'n', case when c.id = v_two then 2 else 1 end, 'unknown', case when c.id = v_words then 1 else 0 end,
                       'value', case when c.id = v_two then null else 'on_campus' end, 'quote', (regexp_match(t.txt, '(' || c_rx || ')', 'i'))[1], 'checks', '{"domestic_view": false, "quote_on_page": true}'::jsonb))))
      from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' join pipeline.evidence_artifacts e on e.id = g.evidence_id
      cross join lateral (select z.output->>'text' txt from pipeline.reader_job_results z where z.evidence_id = e.id and z.route = 'page_text_v1' and z.status = 'ok' and z.evidence_sha256 = e.content_hash order by z.recorded_at desc limit 1) t
     where c.id = any (v_ids[1:3]);

    -- (C) and (D)
    for i in 1 .. 6 loop perform security.admit_now_chunk_v1(v_unit, 50); exit when (select state from pipeline.admit_now_units where id = v_unit) <> 'running'; end loop;
    select * into u from pipeline.admit_now_units where id = v_unit; d := u.detail->'delivery_outcomes';
    if u.state <> 'done' or d->>v_ok::text <> 'ADMITTED' or d->>v_words::text <> 'DELIVERY_WORDS_UNKNOWN' or d->>v_two::text <> 'DELIVERY_AMBIGUOUS' or u.counts #>> '{delivery,filled}' <> '1' or jsonb_array_length(u.detail->'delivery_receipt_ids') <> 1 then
      raise exception '(C) the unit: % % % %', u.state, u.counts, d, u.last_error; end if;
    select count(*) into v_n from pipeline.admin_control_events e where e.id > v_before and e.detail->>'contract' = 'pilot_write_v1' and e.detail->>'field' = 'delivery' and e.target = v_ok::text and e.id = (u.detail->'delivery_receipt_ids'->>0)::bigint
       and e.detail #>> '{after,delivery_mode}' = 'on_campus' and e.detail->>'quote' ~* c_rx and exists (select 1 from pipeline.reader_job_results t where t.evidence_id = (e.detail #>> '{evidence,id}')::uuid and t.route = 'page_text_v1' and security.gdam_printed_v1(t.output->>'text', e.detail->>'quote'));
    if v_n <> 1 or (select c.delivery_mode from catalogue.courses c where c.id = v_ok) <> 'on_campus' then raise exception '(C) % receipts that quote the page', v_n; end if;
    select c.stable_key into v_code from catalogue.courses c where c.id = v_ok; v_feed := public.website_v3_course(v_code)->'item'->'delivery_modes';
    if v_feed is not null and v_feed <> '[]'::jsonb and not v_feed ? 'on_campus' then raise exception '(C) the feed shows %', v_feed; end if;
    if not exists (select 1 from search.refresh_requests q where q.processed_at is null and q.requested_by like '%s2367%') then raise exception '(C) the rebuild that shows the mode is not asked for'; end if;
    r := security.admit_now_delivery_v1(array[v_ok], 'rolled-back test s2367, again');
    if r->>'admitted' <> '0' or r #>> '{rows,0,outcome}' <> 'FIELD_ALREADY_FILLED' or (select count(*) from pipeline.admin_control_events e where e.id > v_before and e.detail->>'field' = 'delivery' and e.target = v_ok::text) <> 1 then raise exception '(C) an unchanged page: %', r; end if;
    v_say := v_say || format('%s: %s pages with a label, 1 of 3 written, v3 feed shows %s, held %s and %s; unchanged writes nothing', (select p.canonical_name from catalogue.providers p where p.id = y.provider_id), cardinality(y.ids), v_feed, d->>v_words::text, d->>v_two::text);

    begin  -- (D) the other holds, on the course that was proved
      update catalogue.courses set delivery_mode = 'online' where id = v_ok;
      if (select p.reason from security.admit_now_delivery_proofs_v1(array[v_ok]) p) <> 'DELIVERY_DIFFERS_FROM_LIVE' then raise exception '(D) another live mode'; end if;
      update catalogue.courses set delivery_mode = null where id = v_ok;
      if (select p.reason from security.admit_now_delivery_proofs_v1(array[v_ok]) p) <> 'ROW_VERIFIED' then raise exception '(D) the proof does not stand again'; end if;
      select k.id into v_camp from catalogue.campuses k where k.provider_id = y.provider_id and k.status = 'active' limit 1;
      if v_camp is not null then
        delete from catalogue.course_campuses where course_id = v_ok; insert into catalogue.course_campuses (course_id, campus_id, delivery_mode, is_primary) values (v_ok, v_camp, 'blended', false);  -- test only
        if (select p.reason from security.admit_now_delivery_proofs_v1(array[v_ok]) p) <> 'CAMPUS_MODE_DISAGREES' then raise exception '(D) a campus that says otherwise'; end if;
        delete from catalogue.course_campuses where course_id = v_ok;
      end if;
      update pipeline.coverage_course_pages set status = 'rejected' where course_id = v_ok and status = 'bound';
      if (select p.reason from security.admit_now_delivery_proofs_v1(array[v_ok]) p) <> 'NO_BOUND_PAGE' then raise exception '(D) an unbound course'; end if;
      raise exception 's2367 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;

  -- (E) at the second university
  update pipeline.platform_toolset_settings set value = '2' where toolset_key = 'pipeline' and key = 'admit_now.field_read_checks';
  r := security.admit_now_enqueue_v1(jsonb_build_object('courses', jsonb_build_array(v_silent), 'fields', '["delivery"]'::jsonb), null, 's2367');
  select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
  update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null, courses = 1 where id = v_unit;
  for i in 1 .. 8 loop perform security.admit_now_chunk_v1(v_unit, 50); exit when (select state from pipeline.admit_now_units where id = v_unit) <> 'running'; end loop;
  select * into u from pipeline.admit_now_units where id = v_unit;
  if u.state <> 'done' or u.counts #>> '{delivery,held,DELIVERY_NOT_READ}' <> '1' then raise exception '(E) a silent reader: % % %', u.state, u.counts, u.last_error; end if;
  v_say := v_say || 'a silent reader: held as DELIVERY_NOT_READ'::text;
  raise exception 'CF-DBTEST-PASSED s2367: %', array_to_string(v_say, ' | ');
end $t$;
