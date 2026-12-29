-- CF-247 s2294 Admit-EnglishNamedCourses (approved by COORD-S1, release 476 section 2, as sized 30 Dec 2026, 08:36; author lane S1-Build-2; S1-Build numbers,
-- merges and deploys). Database only. Generic engine: no university, country, course, phrase, score, amount or date is written here.
--   Admit now has no English step: a course whose own page proves its score stays empty, because the enqueue refuses the field. The change:
--   (1) security.admit_now_english_proofs_v1 (reads only): for named courses, the D74 proof of the course's own bound copy, from the newest signed read of exactly
--       its bytes that is fresh (d74.intake_lookback_days) and read the active English mapping: the container's rows where they stand, else D74's own proof of the
--       signed page text (security.d74_english_proofs_pick_v1, d74_english_test_proofs_ck_v1). Nothing here reads a page, and no check of either is changed.
--       It holds by name a course that has any active score, a lock, a waiting or blocking Layer 4 item, no bound page, a refused or shared page, a page of another
--       course, a page closed to international students, no such read, or a proof without all four parts. A test whose same score was taken back before stays out.
--       Where the page prints an IELTS requirement that is not proved, its other tests wait with it.
--   (2) security.admit_now_english_v1 (preview unless asked to write): the first fill only, each test one row and one receipt (pilot_write_v1); a row withdrawn earlier
--       is filled again in place, its old values kept in pipeline.field_supersessions. Each course stands alone: both feeds are read back, and a feed that shows another
--       score undoes that course. Never a university's default score: only words on the course's own copy.
--   (3) "english" is a field of Admit now, for named courses only; it is run only when it is named. security.d74_english_batch_v1 is not used or changed.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule row or schedule. No temporary objects. Nothing is admitted by this file.
-- Replaces: security.admit_now_enqueue_v1 (md5 b8476137), security.admit_now_next_field_v1 (1ebe40a4), security.admit_now_field_chunk_v1 (e52b803f), by exact
--           replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2294-admit-english-named-courses-contract.spec.mjs; rolled-back database test supabase/tests/s2294_admit_english_named_courses.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.admit_now_enqueue_v1(jsonb,uuid,text)', 'b8476137140142e1bb78126fff0668d1'),
      ('security.admit_now_next_field_v1(uuid)', '1ebe40a44ed96ff6402d268884e65642'),
      ('security.admit_now_field_chunk_v1(uuid)', 'e52b803facbb96e8ac144dc4f398c412')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then raise exception 's2294 pre-flight: % is not the live definition this change replaces', r.f; end if;
  end loop;
  if to_regprocedure('security.admit_now_english_v1(uuid[],text,boolean)') is not null then raise exception 's2294 pre-flight: the English step already exists'; end if;
  perform set_config('s2294.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

-- (1) the proofs: reads only
create or replace function security.admit_now_english_proofs_v1(p_courses uuid[])
returns table(course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text, detail jsonb)
language plpgsql security definer set search_path to ''
as $function$
declare
  r record; j record; t record; v_year integer := security.d74_reporting_year_v1(); v_reason text; v_ident jsonb; v_aud jsonb; v_hold text; v_n integer; v_pages text := coalesce(current_setting('cf.d74_proof_pages', true), '');
  v_part constant text := '^[0-9]+([.][0-9]+)?$';
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  for r in
    select x.id rid, c.id, c.provider_id pid, c.lifecycle_status, g.evidence_id ev, g.read_status, e.source_url, e.content_hash, e.storage_path, e.valid_to
      from (select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null) x left join catalogue.courses c on c.id = x.id
      left join lateral (select gg.evidence_id, gg.read_status from pipeline.coverage_course_pages gg where gg.course_id = x.id and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) g on true
      left join pipeline.evidence_artifacts e on e.id = g.evidence_id order by c.provider_id, x.id
  loop
    course_id := r.rid; provider_id := r.pid; evidence_id := r.ev; url := r.source_url; sha256 := r.content_hash; job_id := null;
    test_code := null; overall := null; components := null; quote := null; detail := null; v_ident := null; v_aud := null; j := null;
    v_reason := case
      when r.id is null then 'COURSE_UNKNOWN'
      when r.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      when exists (select 1 from catalogue.course_english_requirements q where q.course_id = r.id and q.status = 'active') then 'ENGLISH_ALREADY_LIVE'
      when exists (select 1 from pipeline.manual_locks m where (m.entity = 'course' and m.entity_id = r.id or m.entity = 'provider' and m.entity_id = r.pid) and (m.field like '%english%' or m.field = 'all')) then 'MANUAL_LOCK'
      when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = r.id and i.field_code = 'course_english' and i.status = 'pending') then 'LAYER4_PENDING'
      when security.layer4_entity_or_parent_blocked('course', r.id, 'operational') then 'COURSE_HELD_BY_LAYER4'
      when r.ev is null then 'NO_BOUND_PAGE'
      when r.storage_path is null or coalesce(r.content_hash, '') !~ '^[0-9a-f]{64}$' or r.valid_to <= now() then 'COPY_NOT_OPEN'
      when security.provider_page_host_v1(r.pid, r.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
      when security.page_refused_v1(r.id, r.source_url) then 'PAGE_REFUSED'
      when (select count(distinct s.course_id) from pipeline.coverage_course_pages s where s.evidence_id = r.ev and s.status = 'bound') > 1 then 'SHARED_PAGE'
      when security.d74_write_stop_v1(r.pid, 'english', v_year) is not null then security.d74_write_stop_v1(r.pid, 'english', v_year)
    end;
    if v_reason is null then
      select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = r.id)) into v_ident from security.course_identity_v2(r.pid, r.ev) i;
      if coalesce((v_ident->>'n')::int, 0) <> 1 or (v_ident->>'this')::boolean is distinct from true then v_reason := 'IDENTITY_NOT_THIS_COURSE'; detail := v_ident; end if;
    end if;
    if v_reason is null then
      v_aud := security.page_audience_outcome_v1(r.pid, r.ev);
      if v_aud is not null then v_reason := 'AUDIENCE_' || upper(coalesce(v_aud->>'outcome', 'unread')); detail := v_aud; end if;
    end if;
    if v_reason is null then
      -- the newest fresh signed read of these bytes; the one that read the active English mapping, where one did
      select k.id, z.ok into j from pipeline.reader_job_item_results x join pipeline.reader_jobs k on k.id = x.job_id and k.route = 'fields_v1' and k.state = 'done'
        cross join lateral (select security.d74_job_mapping_qualified_v1(r.pid, k.id, 'english') ok) z
       where x.evidence_id = r.ev and x.route = 'fields_v1' and x.status = 'ok' and x.evidence_sha256 = r.content_hash
         and coalesce(k.finished_at, k.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
       order by z.ok desc, coalesce(k.finished_at, k.created_at) desc, k.id limit 1;
      job_id := j.id;
      v_reason := case when j.id is null then 'NO_FRESH_SIGNED_READ' when not j.ok then 'MAPPING_VERSION_NOT_QUALIFIED' end;
    end if;
    if v_reason is not null then reason := v_reason; return next; continue; end if;

    perform set_config('cf.d74_proof_pages', r.ev::text, true);  -- the proofs of this one page of the job, not of every page it read
    v_n := 0; v_hold := null;
    for t in
      select 'IELTS'::text code, p.overall ov, p.components comps, p.quote q, p.reason why, p.course_id cid, p.sha256 sha from security.d74_english_proofs_pick_v1(r.pid, j.id, v_year) p where p.evidence_id = r.ev
      union all
      select * from (select p.test_code, p.overall, p.components, p.quote, p.reason, p.course_id, p.sha256 from security.d74_english_test_proofs_ck_v1(r.pid, j.id, v_year) p where p.evidence_id = r.ev order by p.row_number) o
    loop
      v_n := v_n + 1; test_code := t.code; overall := t.ov; components := t.comps; quote := t.q; detail := null;
      reason := case
        when t.why is distinct from 'ROW_VERIFIED' and t.why is distinct from 'ROW_SUPERSEDES' then coalesce(t.why, 'NO_REASON')
        when t.cid is distinct from r.id then 'PROOF_OF_ANOTHER_COURSE'
        when t.sha is distinct from r.content_hash then 'RETAINED_HASH_MISMATCH'
        when jsonb_typeof(t.comps) is distinct from 'object' or (select count(*) from unnest(array['listening', 'reading', 'writing', 'speaking']) b where t.comps->>b ~ v_part) <> 4  -- fixed: the four parts of every test
             or (t.ov is null and t.code <> 'OET') then 'FOUR_PARTS_NOT_PROVED'
        when exists (select 1 from catalogue.course_english_requirements q join ref.english_tests e on e.id = q.english_test_id and e.code = t.code
                      where q.course_id = r.id and q.status = 'withdrawn' and q.overall_score is not distinct from t.ov and q.component_scores = t.comps) then 'SCORE_WITHDRAWN_BEFORE'
        when v_hold is not null then 'IELTS_NOT_PROVED'
        else 'ROW_VERIFIED' end;
      if t.code = 'IELTS' and reason <> 'ROW_VERIFIED' then v_hold := reason; end if;
      if reason = 'IELTS_NOT_PROVED' then detail := jsonb_build_object('ielts', v_hold); end if;
      return next;
    end loop;
    perform set_config('cf.d74_proof_pages', v_pages, true);
    if v_n = 0 then test_code := null; overall := null; components := null; quote := null; detail := null; reason := 'NO_ENGLISH_ON_PAGE'; return next; end if;
  end loop;
end $function$;
comment on function security.admit_now_english_proofs_v1(uuid[]) is 'CF-247 s2294: what the newest fresh signed read of each named course''s own bound copy proves about its English scores, or why it holds. Reads only.';

-- (2) the writer
create or replace function security.admit_now_english_v1(p_courses uuid[], p_reason text, p_preview boolean default true)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare
  v_reason text := left(btrim(coalesce(p_reason, '')), 500); v_max integer := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::int);
  v_course uuid; p record; q jsonb; v_row jsonb; v_test uuid; v_source uuid; v_event bigint; v_disp text; v_msg text; v_rows jsonb := '[]'::jsonb; v_mine jsonb; v_counts jsonb := '{}'::jsonb; v_done uuid[] := '{}';
  v_pub jsonb; v_feed jsonb; v_name text; v_seen jsonb; v_key text; v_list jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(p_courses) > v_max then raise exception 'INVALID_INPUT: % courses named; at most % in one call (admit_now.entry_courses_per_call)', cardinality(p_courses), v_max using errcode = '22023'; end if;
  for v_course in select distinct z from unnest(p_courses) z where z is not null order by z loop
    v_mine := '[]'::jsonb;
    begin  -- each course stands alone: what fails here undoes this course only
      -- every proof is made behind the course's lock, never before it
      if not p_preview then perform pg_advisory_xact_lock(hashtextextended('course_english:' || v_course::text, 0)); end if;
      for p in select * from security.admit_now_english_proofs_v1(array[v_course]) loop
        v_disp := p.reason; v_row := null; v_event := null; q := null;
        if v_disp = 'ROW_VERIFIED' and not p_preview then
          select e.id into v_test from ref.english_tests e where e.code = p.test_code;
          v_source := security.coverage_sweep_source(p.provider_id);
          if v_test is null then raise exception 'aeng:TEST_NOT_KNOWN: %', p.test_code; elsif v_source is null then raise exception 'aeng:NATIVE_SOURCE_MISSING'; end if;
          select to_jsonb(x) into q from catalogue.course_english_requirements x where x.course_id = v_course and x.english_test_id = v_test for update;
          if q is null then
            insert into catalogue.course_english_requirements as x (course_id, english_test_id, overall_score, component_scores, source_id, evidence_id, confidence, source_requirement_key, status, last_verified_at, notes)
            values (v_course, v_test, p.overall, p.components, v_source, p.evidence_id, security.pipeline_num_v1('structured_intake.confidence_verified', 0.9), 'd74:' || p.evidence_id, 'active', now(),
                    'Admit now, from the course''s own page (s2294)') returning to_jsonb(x) into v_row;
          elsif q->>'status' <> 'active' then  -- one row a test: the row taken down earlier is filled again, its old values kept
            update catalogue.course_english_requirements x set overall_score = p.overall, component_scores = p.components, score_grade = null, subtest_grades = null, source_id = v_source, evidence_id = p.evidence_id,
                   confidence = security.pipeline_num_v1('structured_intake.confidence_verified', 0.9), source_requirement_key = 'd74:' || p.evidence_id, status = 'active', last_verified_at = now(), valid_to = null,
                   notes = left(coalesce(x.notes, '') || ' | filled again by Admit now, from the course''s own page (s2294) ' || to_char(now(), 'YYYY-MM-DD'), 1000)
             where x.id = (q->>'id')::uuid and x.status = q->>'status' returning to_jsonb(x) into v_row;
          end if;
          if v_row is null or v_row->>'status' <> 'active' then raise exception 'aeng:NOT_WRITTEN: % %', p.test_code, coalesce(v_row->>'status', 'a lock, a gate or another writer holds the row'); end if;
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('english', 'admit_now_english', v_row->>'id',
                  jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now_english_v1', 'method', 'row_verified', 'table', 'catalogue.course_english_requirements', 'row_id', v_row->>'id', 'provider_id', p.provider_id,
                                     'course_id', v_course, 'source_id', v_source, 'reader_job_id', p.job_id, 'write', 'insert', 'test_code', p.test_code, 'quote', p.quote, 'before', q,
                                     'after', (select jsonb_object_agg(k, v_row->k) from unnest(array['course_id', 'english_test_id', 'overall_score', 'component_scores', 'status', 'source_id', 'evidence_id']) k),
                                     'evidence', jsonb_build_object('id', p.evidence_id, 'sha256', p.sha256, 'url', p.url), 'reason', v_reason, 'reversible', true,
                                     'reverse', 'security.course_english_row_withdraw_v1(array[<row id>], <reason>, <actor>, <evidence id>, <approved ref>)',
                                     'decision', 'COORD-S1 release 476 section 2 (Admit-EnglishNamedCourses)'), auth.uid()) returning id into v_event;
          if q is not null then
            insert into pipeline.field_supersessions (field, provider_id, course_id, superseded_row_ids, new_row_id, mode, before, after_evidence_id, quote)
            values ('english', p.provider_id, v_course, array[(v_row->>'id')::uuid], (v_row->>'id')::uuid, 'in_place', q, p.evidence_id, p.quote);
          end if;
          v_disp := 'ADMITTED';
        end if;
        v_mine := v_mine || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('course_id', v_course, 'provider_id', p.provider_id, 'outcome', v_disp, 'test', p.test_code, 'overall', p.overall, 'parts', p.components,
                    'quote', p.quote, 'evidence_id', p.evidence_id, 'reader_job_id', p.job_id, 'row_id', v_row->>'id', 'receipt_id', v_event, 'detail', p.detail)));
      end loop;
      if exists (select 1 from jsonb_array_elements(v_mine) z where z.value->>'outcome' = 'ADMITTED') then
        v_pub := coalesce(v_pub, '[]'::jsonb) || jsonb_build_array(security.gdam_publish_v1(array[v_course], 'courses', 'english'));
        -- both feeds, read back (read only): each written score under its test; a feed with another score, or an error, undoes this course; a feed that does not show the
        -- course at all, or has not taken the write in yet, is named and stays
        select c.stable_key into v_key from catalogue.courses c where c.id = v_course; v_seen := '{}'::jsonb;
        foreach v_name in array array['website', 'zoho'] loop
          begin
            v_feed := case v_name when 'website' then public.website_v3_course(v_key) else public.zoho_v3_course(v_key) end;
          exception when others then raise exception 'aeng:CONSUMER_MISMATCH: the % feed gives an error', v_name; end;
          v_list := case when jsonb_typeof(v_feed #> '{item,english_requirements}') = 'array' then v_feed #> '{item,english_requirements}' else '[]'::jsonb end;
          v_seen := v_seen || jsonb_build_object(v_name, case when v_feed is null or v_feed ? 'error' then 'not_in_feed' when v_list = '[]'::jsonb then 'lag' else 'showing' end);
          if v_seen->>v_name = 'showing' and exists (select 1 from jsonb_array_elements(v_mine) z where z.value->>'outcome' = 'ADMITTED' and not exists (
               select 1 from jsonb_array_elements(v_list) f where f.value->>'test_code' = z.value->>'test' and (f.value->>'min_overall_score')::numeric is not distinct from (z.value->>'overall')::numeric)) then
            raise exception 'aeng:CONSUMER_MISMATCH: the % feed does not show the written score', v_name; end if;
        end loop;
        v_mine := (select jsonb_agg(z.value || jsonb_build_object('feeds', v_seen)) from jsonb_array_elements(v_mine) z);
        v_done := v_done || v_course;
      end if;
    exception when others then
      get stacked diagnostics v_msg = message_text;
      v_mine := jsonb_build_array(jsonb_build_object('course_id', v_course, 'outcome', case when v_msg like 'aeng:%' then split_part(v_msg, ':', 2) else 'WRITE_REFUSED' end, 'detail', left(v_msg, 300)));  -- fixed: display width of a refusal message
    end;
    v_rows := v_rows || v_mine;
  end loop;
  select coalesce(jsonb_object_agg(s.o, s.n), '{}'::jsonb) into v_counts from (select z.value->>'outcome' o, count(*) n from jsonb_array_elements(v_rows) z group by 1) s;
  return jsonb_build_object('route', 'security.admit_now_english_v1', 'preview', p_preview, 'counts', v_counts, 'admitted', coalesce((v_counts->>'ADMITTED')::int, 0), 'courses', cardinality(v_done), 'rows', v_rows, 'publish', v_pub);
end $function$;
comment on function security.admit_now_english_v1(uuid[], text, boolean) is 'CF-247 s2294: the first fill of the English scores of named courses, from the D74 proof of their own bound page; preview by default; one receipt a row; reversed by security.course_english_row_withdraw_v1.';

-- (3) the step of Admit now
create or replace function security.admit_now_english_step_v1(p_unit uuid)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2294: one step takes the next named courses of the unit; counts are courses (filled, unchanged = a score is already live, failed, held by name)
declare u pipeline.admit_now_units; v jsonb := security.admit_now_zero_v1(); v_ids uuid[]; v_at integer; v_max integer := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::int); r jsonb; c record; v_receipts jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  if u.id is null then raise exception 'INVALID_INPUT: unknown Admit now unit' using errcode = '22023'; end if;
  if coalesce(cardinality(u.course_ids), 0) = 0 then return jsonb_build_object('state', 'done', 'counts', security.admit_now_hold_v1(v, 'ENGLISH_NEEDS_NAMED_COURSES'), 'examined', 0); end if;
  v_at := coalesce((u.detail->>'english_at')::int, 0);
  v_ids := array(select x from (select distinct y x from unnest(u.course_ids) y) z order by x offset v_at limit v_max);
  if cardinality(v_ids) = 0 then return jsonb_build_object('state', 'done', 'counts', v, 'examined', 0); end if;
  r := security.admit_now_english_v1(v_ids, 'Admit now english (s2294), unit ' || u.id, false);
  for c in select z.value->>'course_id' id, bool_or(z.value->>'outcome' = 'ADMITTED') filled, (array_agg(z.value->>'outcome' order by (z.value->>'test' = 'IELTS') desc nulls last))[1] why from jsonb_array_elements(r->'rows') z group by 1 loop
    if c.filled then v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + 1));
    elsif c.why = 'ENGLISH_ALREADY_LIVE' then v := jsonb_set(v, '{unchanged}', to_jsonb((v->>'unchanged')::int + 1));
    elsif c.why = 'WRITE_REFUSED' then v := jsonb_set(v, '{failed}', to_jsonb((v->>'failed')::int + 1));
    else v := security.admit_now_hold_v1(v, c.why); end if;
  end loop;
  v := jsonb_set(v, '{read}', to_jsonb(cardinality(v_ids)));
  select coalesce(jsonb_agg(z.value->'receipt_id'), '[]'::jsonb) into v_receipts from jsonb_array_elements(r->'rows') z where z.value->>'receipt_id' is not null;
  return jsonb_build_object('state', case when cardinality(v_ids) < v_max then 'done' else 'more' end, 'counts', v, 'receipts', jsonb_array_length(v_receipts), 'receipt_ids', v_receipts, 'examined', cardinality(v_ids),
                            'detail', jsonb_build_object('english_at', v_at + cardinality(v_ids)));
end $function$;

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    (1, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$'intakes', 'deadline', 'aer'))) then$a$, $b$'intakes', 'deadline', 'aer', 'english'))) then$b$),
    (2, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$fields are links, fees, intakes, deadline and aer'$a$, $b$fields are links, fees, intakes, deadline, aer and english'$b$),
    (3, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$array['links', 'fees', 'intakes', 'deadline', 'aer']) with ordinality$a$, $b$array['links', 'fees', 'intakes', 'deadline', 'aer', 'english']) with ordinality$b$),
    (4, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$  v_list := p_request->v_scope;
$a$, $b$  v_list := p_request->v_scope;
  -- CF-247 s2294: english is named to be run, and only for named courses
  if 'english' = any (v_fields) and v_scope <> 'courses' then raise exception 'INVALID_INPUT: english is admitted for named courses; give courses, not universities' using errcode = '22023'; end if;
$b$),
    (5, 'security.admit_now_next_field_v1(uuid)', $a$array['deadline', 'aer']$a$, $b$array['deadline', 'aer', 'english']$b$),
    (6, 'security.admit_now_field_chunk_v1(uuid)', $a$when 'aer' then security.admit_now_aer_v1(u.id) end;$a$, $b$when 'aer' then security.admit_now_aer_v1(u.id)
                            when 'english' then security.admit_now_english_step_v1(u.id) end;  -- CF-247 s2294$b$)) v(n, f, a, b) order by n
  loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2294: place % in % is not found exactly once', r.n, r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

revoke all on function security.admit_now_english_proofs_v1(uuid[]), security.admit_now_english_v1(uuid[], text, boolean), security.admit_now_english_step_v1(uuid) from public, anon, authenticated;
grant execute on function security.admit_now_english_proofs_v1(uuid[]), security.admit_now_english_v1(uuid[], text, boolean) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.admit_now_english_proofs_v1', 'L4 admit', 'Admission', 'What the own bound page of named courses proves about their English scores; reads only', 'active', '{}'::text[], 's2294', 'COORD-S1 release 476 section 2'),
  ('function', 'security.admit_now_english_v1', 'L4 admit', 'Admission', 'First fill of the English scores of named courses, one receipt a row, both feeds read back', 'active', '{}'::text[], 's2294', 'COORD-S1 release 476 section 2'),
  ('function', 'security.admit_now_english_step_v1', 'L4 admit', 'Admission', 'Admit now: the english step of a unit of named courses', 'active', '{}'::text[], 's2294', 'COORD-S1 release 476 section 2')
on conflict do nothing;

do $post$
begin
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and p.proname like 'admit\_now\_%' and p.prosrc like '%''english''%') < 4 then raise exception 's2294 read-back: a place is missing'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2294.cron') then raise exception 's2294 read-back: the active jobs changed'; end if;
end $post$;
