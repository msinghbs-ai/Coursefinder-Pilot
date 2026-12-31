-- Guards: CF-247 s2350 EnglishReplace-SameCoursePage (COORD-S1 releases 591 sections 2 and 5, 593 section 1). Run after its own migration, then rolled back. Courses, copies and scores are picked at run time.
--   (1) the guard on live rows: over a sample of courses whose live IELTS score rests on another address than their bound page, each answer counted by name; no answer gives way to a page that is not proved by code;
--   (2) refused: another course's page; the own binding on another course's copy; a page proved by its title alone; a past edition; a live copy that is not older; the same copy; a live row without evidence;
--   (3) the declared international view of the same page gives way without a code (security.d74_same_course_page_v2);
--   (4) the whole route on real courses, one by one: a live score of the university's general English page (a copy that many courses' scores rest on) and one of the course's page under another address are
--       replaced by the score of the course's own bound page, two receipts, both feeds; put back by the receipt, byte for byte; a preview writes nothing.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_say text[] := '{}'; x record; y record; c record; v_n jsonb; r jsonb; v_was jsonb; v_ev bigint; v_shape text; v_done text[] := '{}'; v_doc uuid; v_ids uuid[]; v_key text; v jsonb; z jsonb; v_t0 timestamptz := clock_timestamp(); v_rows jsonb;
  v_ielts uuid := (select id from ref.english_tests where code = 'IELTS');
begin
  -- (1)
  select jsonb_object_agg(q.w, q.n) into v_n from (select coalesce(s.w, 'GIVES_WAY') w, count(*) n from (
      select security.admit_now_replace_guard_v2(p.oe, p.be, p.course_id) w from (
        select q.course_id, q.evidence_id oe, g.evidence_id be from catalogue.course_english_requirements q join catalogue.courses k on k.id = q.course_id and k.lifecycle_status = 'active'
          join pipeline.mapping_module_state m on m.provider_id = k.provider_id and m.module = 'english' and m.active_version is not null
          join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound' where q.status = 'active' and q.english_test_id = v_ielts
           and security.admit_now_replace_guard_v1(q.evidence_id, g.evidence_id) = 'LIVE_FROM_ANOTHER_DOCUMENT' order by md5(q.id::text) limit 150) p) s group by 1) q;
  if coalesce((v_n->>'GIVES_WAY')::int, 0) < 20 then raise exception '(1) %', v_n; end if;
  v_say := v_say || format('(1) 150 live scores of another address: %s', v_n);

  -- a course proved by code whose live score gives way now
  select p.* into c from (select q.course_id, k.provider_id, q.evidence_id oe, g.evidence_id be from catalogue.course_english_requirements q join catalogue.courses k on k.id = q.course_id and k.lifecycle_status = 'active'
      join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound' where q.status = 'active' and q.english_test_id = v_ielts and security.admit_now_replace_guard_v1(q.evidence_id, g.evidence_id) = 'LIVE_FROM_ANOTHER_DOCUMENT'
      order by md5(q.id::text) limit 200) p where security.admit_now_replace_guard_v2(p.oe, p.be, p.course_id) is null limit 1;
  select g.course_id, g.evidence_id be into strict y from pipeline.coverage_course_pages g join catalogue.courses k on k.id = g.course_id and k.lifecycle_status = 'active' where g.provider_id = c.provider_id and g.course_id <> c.course_id and g.status = 'bound'
     and exists (select 1 from security.course_identity_v2(c.provider_id, g.evidence_id) i where i.course_id = g.course_id and i.step = 1) order by md5(g.course_id::text) limit 1;
  -- (2)
  if security.admit_now_replace_guard_v2(c.oe, y.be, c.course_id) <> 'LIVE_FROM_ANOTHER_DOCUMENT' then raise exception '(2) the page of another course'; end if;
  begin
    update pipeline.coverage_course_pages g set status = 'superseded' where g.course_id = y.course_id; update pipeline.coverage_course_pages g set evidence_id = y.be where g.course_id = c.course_id and g.status = 'bound';
    if security.admit_now_replace_guard_v2(c.oe, y.be, c.course_id) <> 'OWN_PAGE_NOT_PROVED_BY_CODE' then raise exception '(2) a binding on another course''s copy: %', security.admit_now_replace_guard_v2(c.oe, y.be, c.course_id); end if;
    raise exception 's2350 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  begin
    update pipeline.evidence_artifacts e set source_url = regexp_replace(e.source_url, '^(https?://[^/]+/)', '\1' || (security.d74_reporting_year_v1() - 2) || '/') where e.id = c.be;
    update pipeline.evidence_artifacts e set source_url = regexp_replace(e.source_url, '/20[0-9]{2}/', '/', 'g') where e.id = c.be and security.admit_now_replace_guard_v2(c.oe, c.be, c.course_id) is null;
    update pipeline.evidence_artifacts e set source_url = regexp_replace(e.source_url, '^(https?://[^/]+/)', '\1' || (security.d74_reporting_year_v1() - 2) || '/') where e.id = c.be and e.source_url !~ '/20[0-9]{2}/';
    if security.admit_now_replace_guard_v2(c.oe, c.be, c.course_id) <> 'OWN_PAGE_OF_A_PAST_EDITION' then raise exception '(2) a past edition: %', security.admit_now_replace_guard_v2(c.oe, c.be, c.course_id); end if;
    raise exception 's2350 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  begin
    update pipeline.evidence_artifacts e set captured_at = now() where e.id = c.oe;
    if security.admit_now_replace_guard_v2(c.oe, c.be, c.course_id) <> 'LIVE_FROM_NEWER_COPY' then raise exception '(2) a live copy that is not older'; end if;
    raise exception 's2350 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  if security.admit_now_replace_guard_v2(c.be, c.be, c.course_id) <> 'SAME_COPY_READ_DIFFERENTLY' or security.admit_now_replace_guard_v2(null, c.be, c.course_id) <> 'LIVE_WITHOUT_EVIDENCE' then raise exception '(2) the answers of the first guard'; end if;
  select g.course_id, g.evidence_id be into x from pipeline.coverage_course_pages g join catalogue.courses k on k.id = g.course_id and k.lifecycle_status = 'active' join catalogue.course_english_requirements q on q.course_id = k.id and q.status = 'active'
     and q.english_test_id = v_ielts and security.admit_now_replace_guard_v1(q.evidence_id, g.evidence_id) = 'LIVE_FROM_ANOTHER_DOCUMENT'
     where g.status = 'bound' and g.provider_id in (c.provider_id, (select m.provider_id from pipeline.mapping_module_state m where m.module = 'english' and m.active_version is not null order by md5(m.provider_id::text) limit 1))
       and exists (select 1 from security.course_identity_v2(g.provider_id, g.evidence_id) i where i.course_id = g.course_id and i.step = 3) limit 1;
  if x.course_id is not null and security.admit_now_replace_guard_v2((select q.evidence_id from catalogue.course_english_requirements q where q.course_id = x.course_id and q.status = 'active' and q.english_test_id = v_ielts), x.be, x.course_id) <> 'OWN_PAGE_NOT_PROVED_BY_CODE' then
    raise exception '(2) a page proved by its title alone'; end if;
  v_say := v_say || format('(2) another course''s page, a binding on it, a past edition, a newer live copy, the same copy, no evidence%s: refused by name', case when x.course_id is null then '' else ', a title alone' end);

  -- (3) the plain page of a course and its declared international view
  select v0.provider_id, ltrim(v0.mapping #>> '{page_view,query}', '?') q into x from pipeline.uni_adapter_mapping_versions v0 join pipeline.mapping_module_state s on s.provider_id = v0.provider_id and s.active_version = v0.version
   where v0.mapping #>> '{page_view,type}' = 'query' and nullif(btrim(v0.mapping #>> '{page_view,query}'), '') is not null order by md5(v0.provider_id::text) limit 1;
  if x.provider_id is null then raise exception '(3) setup: no declared view'; end if;
  select g.course_id, g.evidence_id be into strict y from pipeline.coverage_course_pages g join catalogue.courses k on k.id = g.course_id and k.lifecycle_status = 'active' where g.provider_id = x.provider_id and g.status = 'bound' and g.evidence_id is not null order by md5(g.course_id::text) limit 1;
  begin
    insert into pipeline.evidence_artifacts select (jsonb_populate_record(e, jsonb_build_object('id', gen_random_uuid(), 'content_hash', repeat('d', 64), 'captured_at', e.captured_at - interval '20 days', 'source_url', split_part(split_part(e.source_url, '#', 1), '?', 1), 'evidence_group_key', null, 'capture_version', null))).*
      from pipeline.evidence_artifacts e where e.id = y.be returning id into v_doc;
    update pipeline.evidence_artifacts e set source_url = split_part(split_part(e.source_url, '#', 1), '?', 1) || '?' || x.q where e.id = y.be;
    if security.admit_now_replace_guard_v1(v_doc, y.be) <> 'LIVE_FROM_ANOTHER_DOCUMENT' or security.admit_now_replace_guard_v2(v_doc, y.be, y.course_id) is not null then raise exception '(3) the declared view: % / %', security.admit_now_replace_guard_v1(v_doc, y.be), security.admit_now_replace_guard_v2(v_doc, y.be, y.course_id); end if;
    raise exception 's2350 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  v_say := v_say || '(3) the declared view of the same page gives way'::text;

  -- (4)
  for x in select p.*, (select count(*) from catalogue.course_english_requirements s where s.evidence_id = p.oe and s.status = 'active') shared from (
             select q.course_id, k.stable_key, q.evidence_id oe, g.evidence_id be from catalogue.course_english_requirements q join catalogue.courses k on k.id = q.course_id and k.lifecycle_status = 'active'
               join pipeline.mapping_module_state m on m.provider_id = k.provider_id and m.module = 'english' and m.active_version is not null join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
              where q.status = 'active' and q.english_test_id = v_ielts and security.admit_now_replace_guard_v1(q.evidence_id, g.evidence_id) = 'LIVE_FROM_ANOTHER_DOCUMENT'
                and exists (select 1 from pipeline.reader_job_item_results z0 where z0.evidence_id = g.evidence_id and z0.route = 'fields_v1' and z0.status = 'ok' and z0.recorded_at > now() - interval '3 days')
              order by md5(q.id::text || 'x') limit 160) p order by md5(p.course_id::text) loop
    exit when cardinality(v_done) = 2 or clock_timestamp() - v_t0 > interval '80 seconds';
    v_shape := case when x.shared >= 10 then 'general page' else 'other address' end;  -- fixed: a copy that ten or more live scores rest on is no course's own page
    continue when v_shape = any (v_done);
    begin
      select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_english_requirements q where q.course_id = x.course_id;
      select max(id) into v_ev from pipeline.admin_control_events;
      r := security.admit_now_english_replace_v1(array[x.course_id], 'rolled-back test s2350');
      if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_english_requirements q where q.course_id = x.course_id) is distinct from v_was or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.detail->>'course_id' = x.course_id::text) then raise exception '(4) the preview wrote'; end if;
      if r #>> '{rows,0,outcome}' = 'LIVE_FROM_ANOTHER_DOCUMENT' then raise exception '(4) still another document: %', x.stable_key; end if;
      if r #>> '{rows,0,outcome}' = 'UNCHANGED' then  -- the page prints the live score: make the live one half a band lower, as an older rule would be
        update catalogue.course_english_requirements q set overall_score = q.overall_score - 0.5, component_scores = (select jsonb_object_agg(b.key, to_jsonb(b.value::numeric - 0.5)) from jsonb_each_text(q.component_scores) b) where q.course_id = x.course_id and q.status = 'active' and q.english_test_id = v_ielts;
        select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_english_requirements q where q.course_id = x.course_id;
        r := security.admit_now_english_replace_v1(array[x.course_id], 'rolled-back test s2350');
      end if;
      continue when r #>> '{rows,0,outcome}' <> 'WOULD_REPLACE';
      r := security.admit_now_english_replace_v1(array[x.course_id], 'rolled-back test s2350', false);
      if r #>> '{rows,0,outcome}' <> 'REPLACED' then raise exception '(4) %, %: %', v_shape, x.stable_key, left(r::text, 1500); end if;
      v := public.website_v3_course(x.stable_key) #> '{item,english_requirements}'; z := public.zoho_v3_course(x.stable_key) #> '{item,english_requirements}'; v_rows := r #> '{rows,0,tests}';
      if not exists (select 1 from catalogue.course_english_requirements q where q.course_id = x.course_id and q.status = 'active' and q.english_test_id = v_ielts and q.evidence_id = x.be
            and exists (select 1 from jsonb_array_elements(v) f where f->>'test_code' = 'IELTS' and (f->>'min_overall_score')::numeric = q.overall_score) and exists (select 1 from jsonb_array_elements(z) f where f->>'test_code' = 'IELTS' and (f->>'min_overall_score')::numeric = q.overall_score)) then
        raise exception '(4) %: the feeds: % / %', x.stable_key, left(v::text, 400), left(z::text, 400); end if;
      if (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.detail->>'course_id' = x.course_id::text and e.area = 'english') < 2 then raise exception '(4) the receipts'; end if;
      r := security.admit_now_english_put_back_v1(array(select (o->>'new_in')::bigint from jsonb_array_elements(r #> '{rows,0,receipts}') o), 'rolled-back test s2350', 'test');
      if (select jsonb_agg(jsonb_build_object('t', q.english_test_id, 'o', q.overall_score, 'c', q.component_scores, 'e', q.evidence_id, 's', q.status) order by q.id) from catalogue.course_english_requirements q where q.course_id = x.course_id)
         is distinct from (select jsonb_agg(jsonb_build_object('t', w->'english_test_id', 'o', w->'overall_score', 'c', w->'component_scores', 'e', w->'evidence_id', 's', w->'status') order by w->>'id') from jsonb_array_elements(v_was) w) then raise exception '(4) the way back: %', left(r::text, 600); end if;
      v_done := v_done || v_shape; v_say := v_say || format('(4) %s, %s: replaced (%s), two receipts, both feeds, put back', v_shape, x.stable_key, left(v_rows::text, 160));
    end;
  end loop;
  if cardinality(v_done) < 2 then raise exception '(4) only these shapes were reached: % (%)', v_done, array_to_string(v_say, ' | '); end if;
  raise exception 'CF-DBTEST-PASSED s2350: % (% s)', array_to_string(v_say, ' | '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
