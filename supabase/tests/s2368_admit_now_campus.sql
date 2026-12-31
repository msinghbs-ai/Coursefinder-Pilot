-- Guards: CF-247 s2368 AdmitNow-Field-Campus (COORD-S1 release 658 section 8c item 2). Run after s2367 and its own migration, then rolled back.
-- Universities and courses are picked at run time: one university in Australia and one in New Zealand or Canada with two campuses or more, whose stored pages print one of them beside a label. Their courses' campuses are
-- taken off inside this test, the rules are made here ("invented"), and the page text is the container's own stored reading. The container is not called.
--   (A) campus runs only when it is named and only for named courses; its functions are closed to signed-in callers;
--   (B) at both universities: without a pattern the course is answered CAMPUS_NOT_SWITCHED_ON; a course whose page text is not read makes the unit ask for it once, by name, and wait;
--   (C) at both: written with one receipt that quotes the page, the campuses are the university's own, both feeds show as many; the same request again writes nothing;
--   (D) held, each under its own name: a printed name the list does not have (and nothing of that course is written), only words that are no campus, a course taught online, nothing printed;
--   (E) delivery and campus in one request run in that order, so the new campus row takes the course's own delivery mode.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  c_lab constant text := '(?:campus|location)(?:es|s)?[[:space:]]*:?[[:space:]]*'; v_say text[] := '{}'; r jsonb; d jsonb; x record; y record; u pipeline.admit_now_units; v_unit uuid; v_ids uuid[]; v_ok uuid; v_late uuid; v_before bigint; v_pat text; v_names text; v_feed jsonb; v_n integer; v_ev uuid;
begin
  update pipeline.admit_now_units set state = 'done', finished_at = now() where state in ('queued', 'running');  -- test only: rolled back

  -- (A)
  select c.id into v_ok from catalogue.courses c where c.lifecycle_status = 'active' limit 1;
  begin perform security.admit_now_enqueue_v1('{"universities": "all", "fields": ["campus"]}', null, 's2368'); raise exception '(A) taken for every university'; exception when sqlstate '22023' then null; end;
  begin
    r := security.admit_now_enqueue_v1(jsonb_build_object('courses', jsonb_build_array(v_ok)), null, 's2368');
    if r->'fields' ? 'campus' then raise exception '(A) runs without being named: %', r->'fields'; end if;
    raise exception 's2368 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  if has_function_privilege('authenticated', 'security.admit_now_campus_v1(uuid[],text)', 'execute') then raise exception '(A) open to a signed-in caller'; end if;

  for x in select * from (values (1, array['AU']), (2, array['NZ', 'CA'])) k(n, cc) loop
    select w.provider_id, w.ids into y from (select z.provider_id, count(*) n, (array_agg(z.id order by z.id))[1:12] ids from (
      select c.id, c.provider_id, e.id ev, (regexp_match((select t.output->>'text' from pipeline.reader_job_results t where t.evidence_id = e.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = e.content_hash order by t.recorded_at desc limit 1),
               '(?:^|[\r\n])[[:space:]]*' || c_lab || '([^\r\n,|;/]{3,60})', 'i'))[1] lab
        from catalogue.courses c join catalogue.providers p on p.id = c.provider_id and p.lifecycle_status = 'active' and p.publication_status = 'published' join ref.countries k on k.id = p.country_id and k.iso_alpha2 = any (x.cc)
        join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' join pipeline.evidence_artifacts e on e.id = g.evidence_id
       where c.lifecycle_status = 'active' and c.delivery_mode is distinct from 'online' and c.empty_reason_code is null and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id)
         and exists (select 1 from search.course_documents s where s.course_id = c.id) and (select count(*) from catalogue.campuses k2 where k2.provider_id = c.provider_id and k2.status = 'active') > 1
       order by md5(c.id::text) limit 1500) z  -- fixed: the time limit
     where z.lab is not null and security.intake_named_campus_v1(z.provider_id, btrim(z.lab)) is not null and (select count(*) = 1 and bool_and(v.course_id = z.id) from security.course_identity_v2(z.provider_id, z.ev) v)
     group by z.provider_id having count(*) >= 3 order by count(*) desc, z.provider_id limit 1) w;
    if y.provider_id is null then raise exception 's2368 setup: no university with three such pages in %', x.cc; end if;
    delete from catalogue.course_campuses cc where cc.course_id = any (y.ids);  -- test only: rolled back

    -- (B) without a rule
    if (select count(*) from security.admit_now_campus_proofs_v1(y.ids) p where p.reason <> 'CAMPUS_NOT_SWITCHED_ON') > 0 then raise exception '(B) judged without a rule'; end if;
    select string_agg(regexp_replace(k.name, '([.*+?^${}()|\[\]\\])', '\\\1', 'g'), '|' order by length(k.name) desc) into v_names from catalogue.campuses k where k.provider_id = y.provider_id and k.status = 'active';
    perform security.reader_rule_apply_v1('provider', y.provider_id, 'all', 'campus_patterns', to_jsonb(array['(?:^|[\r\n])[[:space:]]*' || c_lab || '(' || v_names || ')']), 'rolled-back test s2368', null);
    v_ids := array(select p.course_id from security.admit_now_campus_proofs_v1(y.ids) p where p.reason = 'ROW_VERIFIED' order by p.course_id limit 3);
    if cardinality(v_ids) < 3 then raise exception 's2368 setup: % proved in %: %', cardinality(v_ids), x.cc, (select jsonb_object_agg(w, n) from (select p.reason w, count(*) n from security.admit_now_campus_proofs_v1(y.ids) p group by 1) q); end if;
    v_ok := v_ids[1]; v_late := v_ids[2];
    select g.evidence_id into v_ev from pipeline.coverage_course_pages g where g.course_id = v_late and g.status = 'bound';
    update pipeline.reader_job_results t set status = 'failed' where t.evidence_id = v_ev and t.route = 'page_text_v1' and t.status = 'ok';  -- test only: this page is not read yet
    get diagnostics v_n = row_count;
    if (select count(*) from security.admit_now_field_unread_v1('campus', v_ids[1:2]) q where q.course_id = v_late and q.route = 'page_text_v1') <> 1 or (select count(*) from security.admit_now_field_unread_v1('campus', v_ids[1:2])) <> 1 then raise exception '(B) the unread course is not the one asked for'; end if;

    select max(id) into v_before from pipeline.admin_control_events;
    r := security.admit_now_enqueue_v1(jsonb_build_object('courses', to_jsonb(v_ids[1:2]), 'fields', '["campus"]'::jsonb), null, 's2368');
    select ru.unit_id into v_unit from pipeline.admit_now_request_units ru where ru.request_id = (r->>'request_id')::uuid;
    update pipeline.admit_now_units set state = 'running', started_at = now(), phase = null, courses = 2 where id = v_unit;
    perform security.admit_now_chunk_v1(v_unit, 50); r := security.admit_now_chunk_v1(v_unit, 50);
    select * into u from pipeline.admit_now_units where id = v_unit; d := u.detail->'campus_reading';
    if r->>'state' <> 'waiting' or d->>'asked' <> '1' or jsonb_array_length(d->'jobs') <> 1 or not exists (select 1 from pipeline.reader_job_manifests m where m.job_id = (d->'jobs'->>0)::uuid and m.route = 'page_text_v1' and m.items_count = 1 and m.items->0->>'evidence_id' = v_ev::text) then
      raise exception '(B) the unit does not ask for that page alone: % % %', r, u.detail, u.last_error; end if;
    if exists (select 1 from catalogue.course_campuses cc where cc.course_id = any (v_ids)) then raise exception '(B) written before the reading'; end if;
    update pipeline.reader_job_results t set status = 'ok' where t.evidence_id = v_ev and t.route = 'page_text_v1' and t.status = 'failed' and nullif(t.output->>'text', '') is not null;  -- the answer: the container's own stored text

    -- (C)
    for i in 1 .. 6 loop perform security.admit_now_chunk_v1(v_unit, 50); exit when (select state from pipeline.admit_now_units where id = v_unit) <> 'running'; end loop;
    select * into u from pipeline.admit_now_units where id = v_unit; d := u.detail->'campus_outcomes';
    if u.state <> 'done' or d->>v_ok::text <> 'ADMITTED' or d->>v_late::text <> 'ADMITTED' or u.counts #>> '{campus,filled}' <> '2' or jsonb_array_length(u.detail->'campus_receipt_ids') <> 2 then raise exception '(C) the unit: % % % %', u.state, u.counts, d, u.last_error; end if;
    select count(*) into v_n from pipeline.admin_control_events e where e.id > v_before and e.detail->>'contract' = 'pilot_write_v1' and e.detail->>'field' = 'campus' and e.target = any (array[v_ok::text, v_late::text])
       and (select count(*) from catalogue.course_campuses cc join catalogue.campuses k on k.id = cc.campus_id and k.provider_id = y.provider_id where cc.course_id::text = e.target and e.detail #> '{after,campus_ids}' ? cc.campus_id::text) = jsonb_array_length(e.detail #> '{after,campus_ids}')
       and exists (select 1 from pipeline.reader_job_results t where t.evidence_id = (e.detail #>> '{evidence,id}')::uuid and t.route = 'page_text_v1' and security.gdam_printed_v1(t.output->>'text', e.detail->>'quote'));
    if v_n <> 2 then raise exception '(C) % receipts that quote the page', v_n; end if;
    v_feed := public.website_v3_course((select c.stable_key from catalogue.courses c where c.id = v_ok))->'item'->'campuses';
    if jsonb_array_length(v_feed) <> (select count(*) from catalogue.course_campuses cc where cc.course_id = v_ok) then raise exception '(C) the feed shows %', v_feed; end if;
    if not exists (select 1 from search.refresh_requests q where q.processed_at is null and q.requested_by like '%s2368%') then raise exception '(C) the rebuild is not asked for'; end if;
    r := security.admit_now_campus_v1(array[v_ok], 'rolled-back test s2368, again');
    if r->>'admitted' <> '0' or r #>> '{rows,0,outcome}' <> 'FIELD_ALREADY_FILLED' then raise exception '(C) an unchanged page: %', r; end if;
    v_say := v_say || format('%s: 2 of 2 written, "%s", v3 feed shows %s; unchanged writes nothing', (select p.canonical_name from catalogue.providers p where p.id = y.provider_id),
                             (select e.detail #>> '{after,printed}' from pipeline.admin_control_events e where e.id > v_before and e.detail->>'field' = 'campus' and e.target = v_ok::text limit 1), v_feed->0->>'city');

    -- (D) the holds, on the third course
    begin
      v_ok := v_ids[3];
      select p.campus_ids[1] into v_ev from security.admit_now_campus_proofs_v1(array[v_ok]) p;
      perform security.reader_rule_apply_v1('provider', y.provider_id, 'all', 'campus_ignore_words', (select jsonb_agg(distinct lower(k.name)) from catalogue.campuses k where k.provider_id = y.provider_id and k.status = 'active'), 'rolled-back test s2368', null);
      if (select p.reason from security.admit_now_campus_proofs_v1(array[v_ok]) p) <> 'ROW_VERIFIED' and (select p.reason from security.admit_now_campus_proofs_v1(array[v_ok]) p) <> 'CAMPUS_NONE_NAMED' then raise exception '(D) words that are no campus'; end if;
      perform security.reader_rule_apply_v1('provider', y.provider_id, 'all', 'campus_ignore_words', null, 'rolled-back test s2368', null);
      update catalogue.campuses set status = 'inactive' where id = v_ev;
      if (select p.reason from security.admit_now_campus_proofs_v1(array[v_ok]) p) <> 'CAMPUS_NAME_UNKNOWN' then raise exception '(D) a name the list does not have: %', (select p.reason from security.admit_now_campus_proofs_v1(array[v_ok]) p); end if;
      r := security.admit_now_campus_v1(array[v_ok], 'rolled-back test s2368, unknown');
      if r->>'admitted' <> '0' or exists (select 1 from catalogue.course_campuses cc where cc.course_id = v_ok) then raise exception '(D) a course with an unknown name was written'; end if;
      update catalogue.campuses set status = 'active' where id = v_ev;
      update catalogue.courses set delivery_mode = 'online' where id = v_ok;
      if (select p.reason from security.admit_now_campus_proofs_v1(array[v_ok]) p) <> 'COURSE_ONLINE_ONLY' then raise exception '(D) a course taught online'; end if;
      update catalogue.courses set delivery_mode = 'blended' where id = v_ok;
      -- (E) the new campus row takes the course's own mode
      r := security.admit_now_campus_v1(array[v_ok], 'rolled-back test s2368, mode');
      if r->>'admitted' <> '1' or exists (select 1 from catalogue.course_campuses cc where cc.course_id = v_ok and cc.delivery_mode <> 'blended') then raise exception '(E) the mode of the new row: %', r; end if;
      delete from catalogue.course_campuses cc where cc.course_id = v_ok;
      perform security.reader_rule_apply_v1('provider', y.provider_id, 'all', 'campus_patterns', '["words no page prints:[[:space:]]*(xyzzy)"]', 'rolled-back test s2368', null);
      if (select p.reason from security.admit_now_campus_proofs_v1(array[v_ok]) p) <> 'CAMPUS_NOT_PRINTED' then raise exception '(D) nothing printed'; end if;
      raise exception 's2368 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;

  if (select max(position(z in pg_get_functiondef('security.admit_now_next_field_v1(uuid)'::regprocedure))) from unnest(array['''delivery'', ''campus''']) z) = 0 then raise exception '(E) the order of the steps'; end if;
  raise exception 'CF-DBTEST-PASSED s2368: %', array_to_string(v_say, ' | ');
end $t$;
