-- CF-247 s2321 Admit-ReplaceChangedEnglishAndEntry (UPDATE-CYCLE-V743.md section 5 piece 2; COORD-S1 releases 520 section 3 and 522 section 3; author lane S1-Build-3; S1-Build numbers, merges
-- and deploys). Database only. Generic engine: no university, country, course, phrase or value is written here.
--   Admit now passes over a course that has a live English score or a live entry wording, so a value that the university changes on the course's own page is never replaced. Two routes, for named
--   courses, both a preview unless asked to write:
--   (1) security.admit_now_english_replace_v1 and (2) security.admit_now_entry_replace_v1. For each course, by itself and behind its lock:
--       compare: the live rows are set aside inside a step that is always undone, and the first-fill proofs (admit_now_english_proofs_v1, admit_now_entry_clause_proofs_v1) answer as for a course
--                without a value. So a new value passes exactly the checks of a first write; no check is copied or loosened;
--       the same value: UNCHANGED, nothing is written;
--       another value, proved on a newer copy of the page the live value was read from: old out (the existing withdrawal route) and new in, in one step, with two receipts;
--       anything that fails, a feed that shows something else included, undoes the step: the old value stays;
--       held by name, and the old value stays: no proof, a lock, an open Layer 4 item, a value a person decided, a value read from another document or from a copy that is not older, the same
--       copy read differently, a value taken back before, an IELTS score that changes while another live test of the course is not proved again, and an entry wording of which the page still prints a
--       sentence outside the clause. (That last one is replaced when the caller names the old rows by id: a person decided that the clause takes their place.)
--   (3) security.admit_now_english_put_back_v1 puts the old score back by the receipt of its replacement; that new score is then not written again. (A replaced entry wording goes back by the two
--       existing routes: course_entry_row_withdraw_v1 for the new row, course_entry_row_restore_v1 for the old ones.)
--   (4) the signed readings of an entry clause are asked for only where a course has no entry wording. A course that is named (public.svc_untether_op_requests_v2) is now read again as well.
--   Nothing calls (1), (2) or (3) by itself.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule row or schedule. No temporary objects. Nothing is written by this file. Spend: none.
-- Replaces: security.untether_entry_clause_requests_v1 (md5 f891a4d5) and public.svc_untether_op_requests_v2 (a601485c), by one exact replacement each, found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2321-admit-replace-changed-english-entry-contract.spec.mjs; rolled-back database tests supabase/tests/s2321_admit_replace_changed_english.sql and s2321_admit_replace_changed_entry.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.untether_entry_clause_requests_v1(uuid)', 'f891a4d522ea86527691d4d7cb78d51d'),
      ('public.svc_untether_op_requests_v2(text,uuid,integer,uuid[])', 'a601485c860c27cdf6f83fa61740e4f8'),
      ('security.admit_now_entry_clause_proofs_v1(uuid[])', '578b7d1d221e071a0c77ea5916d51785'),
      ('security.admit_now_english_proofs_v1(uuid[])', '31aa6b8d5b0da5f724bbdb37f754084c'),
      ('security.course_english_row_withdraw_v1(uuid[],text,text,uuid,text)', 'b2868cbf5dd530c49d2bd939a887495b'),
      ('security.course_entry_row_withdraw_v1(uuid[],text,text,uuid,text)', 'e3638d189e1f3670dfb27b7881a5cd46'),
      ('security.admit_now_entry_clause_v1(uuid[],text)', '544a65e79b5150ea2a52fd0b93fa9ccb')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then raise exception 's2321 pre-flight: % is not the live definition this change reads', r.f; end if;
  end loop;
  if to_regprocedure('security.admit_now_english_replace_v1(uuid[],text,boolean)') is not null then raise exception 's2321 pre-flight: the route already exists'; end if;
  perform set_config('s2321.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

-- whether a live value may give way to one read from another copy: null when it may
create function security.admit_now_replace_guard_v1(p_live_evidence uuid, p_new_evidence uuid)
returns text
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2321: the live value was read from the same page (one address; a fragment or a closing slash makes no other page), from an older copy with other bytes
  select case
    when o.id is null or n.id is null then 'LIVE_WITHOUT_EVIDENCE'
    when o.id = n.id or o.content_hash = n.content_hash then 'SAME_COPY_READ_DIFFERENTLY'
    when rtrim(split_part(o.source_url, '#', 1), '/') is distinct from rtrim(split_part(n.source_url, '#', 1), '/') then 'LIVE_FROM_ANOTHER_DOCUMENT'
    when o.captured_at < n.captured_at then null
    else 'LIVE_FROM_NEWER_COPY' end
    from (select 1) one left join pipeline.evidence_artifacts o on o.id = p_live_evidence left join pipeline.evidence_artifacts n on n.id = p_new_evidence
$function$;
comment on function security.admit_now_replace_guard_v1(uuid, uuid) is 'CF-247 s2321: why a live value does not give way to one read from another copy (another document, a copy that is not older, the same bytes); null when it does.';

-- (1) English
create function security.admit_now_english_replace_v1(p_courses uuid[], p_reason text, p_preview boolean default true)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2321: the live English scores of named courses against the course's own page: the same is left, a changed one is replaced in one step with two receipts, anything else is held by name
declare
  v_reason text := left(btrim(coalesce(p_reason, '')), 400); v_max integer := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::integer);  -- fixed: room for the reason in the receipts
  v_secs numeric := greatest(1, security.pipeline_num_v1('admit_now.field_step_seconds', 20)); v_t0 timestamptz := clock_timestamp(); v_none boolean := true;
  v_course uuid; v_live jsonb; v_new jsonb; v_why text; v_n integer; v_msg text; v_cmp jsonb; v_change jsonb; v_rest jsonb; x jsonb; v_out jsonb; v_row jsonb; v_source uuid; v_event bigint; v_receipts jsonb;
  v_pub jsonb; v_feed jsonb; v_list jsonb; v_seen jsonb; v_name text; v_key text; v_rows jsonb := '[]'::jsonb; v_counts jsonb; v_left uuid[] := '{}'; v_provider uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(p_courses) > v_max then raise exception 'INVALID_INPUT: % courses named; at most % in one call (admit_now.entry_courses_per_call)', cardinality(p_courses), v_max using errcode = '22023'; end if;
  for v_course in select distinct z from unnest(p_courses) z where z is not null order by z loop
    if not v_none and extract(epoch from clock_timestamp() - v_t0) >= v_secs then v_left := v_left || v_course; continue; end if;
    v_none := false; v_why := null; v_new := null; v_cmp := null; v_change := null; v_receipts := null; v_seen := null; v_msg := null;
    begin  -- each course stands alone: what fails here undoes this course only
      if not p_preview then perform pg_advisory_xact_lock(hashtextextended('course_english:' || v_course::text, 0)); end if;  -- the lock of the first-fill writer
      select c.provider_id, c.stable_key into v_provider, v_key from catalogue.courses c where c.id = v_course;
      select jsonb_agg(to_jsonb(q) || jsonb_build_object('test', t.code) order by t.code) into v_live
        from catalogue.course_english_requirements q join ref.english_tests t on t.id = q.english_test_id where q.course_id = v_course and q.status = 'active';
      v_why := case when v_provider is null then 'COURSE_UNKNOWN' when v_live is null then 'NOTHING_LIVE'
                    when exists (select 1 from pipeline.manual_locks m where (m.entity = 'course' and m.entity_id = v_course or m.entity = 'provider' and m.entity_id = v_provider) and (m.field like '%english%' or m.field = 'all')) then 'MANUAL_LOCK' end;
      if v_why is null then
        begin  -- the comparison: always undone
          update catalogue.course_english_requirements q set status = 'withdrawn' where q.course_id = v_course and q.status = 'active';
          get diagnostics v_n = row_count;
          if v_n = jsonb_array_length(v_live) then select jsonb_agg(to_jsonb(p)) into v_new from security.admit_now_english_proofs_v1(array[v_course]) p; end if;
          raise exception 'arep:COMPARED';
        exception when others then
          get stacked diagnostics v_msg = message_text;
          if v_msg <> 'arep:COMPARED' then raise; end if;
          v_msg := null;
        end;
        if v_new is null then v_why := 'LIVE_ROW_HELD';
        elsif v_new #>> '{0,test_code}' is null then v_why := v_new #>> '{0,reason}'; end if;  -- one answer for the whole course: nothing on the page was compared
      end if;
      if v_why is null then
        -- set aside, a live row is a withdrawn one: SCORE_WITHDRAWN_BEFORE says that the page prints that very score, and a test held for that IELTS answer alone is proved
        select jsonb_agg(jsonb_build_object('test', l.value->>'test', 'live', l.value, 'new', n.value, 'state', case
                 when n.value is null then 'NOT_PRINTED'
                 when n.value->>'reason' = 'SCORE_WITHDRAWN_BEFORE' then 'SAME'
                 when n.value->>'reason' = 'ROW_VERIFIED' or n.value->>'reason' = 'IELTS_NOT_PROVED' and n.value #>> '{detail,ielts}' = 'SCORE_WITHDRAWN_BEFORE' then 'CHANGED'
                 else n.value->>'reason' end) order by l.value->>'test')
          into v_cmp from jsonb_array_elements(v_live) l left join jsonb_array_elements(v_new) n on n.value->>'test_code' = l.value->>'test';
        v_change := (select jsonb_agg(z.value) from jsonb_array_elements(v_cmp) z where z.value->>'state' = 'CHANGED');
        v_rest := (select jsonb_agg(z.value) from jsonb_array_elements(v_cmp) z where z.value->>'state' not in ('CHANGED', 'SAME'));
        if v_change is null then
          v_why := case when v_rest is null then 'UNCHANGED' else (select z.value->>'state' from jsonb_array_elements(v_rest) z order by (z.value->>'test' = 'IELTS') desc, (z.value->>'state' = 'NOT_PRINTED'), z.value->>'test' limit 1) end;
        elsif v_rest is not null and v_change @> '[{"test": "IELTS"}]'::jsonb then v_why := 'OTHER_TESTS_NOT_PROVED';  -- they were set beside the old IELTS score
        else
          select coalesce(case when z.value #>> '{live,source_requirement_key}' like 'l4:%' then 'LIVE_SET_BY_A_PERSON' end,
                          security.admit_now_replace_guard_v1((z.value #>> '{live,evidence_id}')::uuid, (z.value #>> '{new,evidence_id}')::uuid),
                          case when exists (select 1 from pipeline.admin_control_events e where e.area = 'english' and e.action = 'admit_now_english_put_back' and e.target = z.value #>> '{live,id}'
                                             and (e.detail #>> '{before,overall_score}')::numeric is not distinct from (z.value #>> '{new,overall}')::numeric
                                             and e.detail #> '{before,component_scores}' = z.value #> '{new,components}') then 'PUT_BACK_BEFORE' end) w
            into v_why from jsonb_array_elements(v_change) z order by w nulls last limit 1;
        end if;
      end if;
      if v_why is null and p_preview then v_why := 'WOULD_REPLACE'; end if;
      if v_why is null then
        v_source := security.coverage_sweep_source(v_provider); v_receipts := '[]'::jsonb;
        if v_source is null then raise exception 'arep:NATIVE_SOURCE_MISSING'; end if;
        -- old out
        v_out := security.course_english_row_withdraw_v1(array(select (z.value #>> '{live,id}')::uuid from jsonb_array_elements(v_change) z), 'replaced by the score now printed on the course''s own page (s2321): ' || v_reason,
                                                         'admit_now_replace', (v_change #>> '{0,new,evidence_id}')::uuid, null);
        if (v_out->>'withdrawn')::integer <> jsonb_array_length(v_change) then raise exception 'arep:OLD_NOT_TAKEN_OUT: %', left(v_out->>'rows', 200); end if;  -- fixed: display width of a refusal message
        -- new in: one row a test, so the row is filled again with its old values kept
        for x in select z.value from jsonb_array_elements(v_change) z loop
          update catalogue.course_english_requirements q set overall_score = (x #>> '{new,overall}')::numeric, component_scores = x #> '{new,components}', score_grade = null, subtest_grades = null, source_id = v_source,
                 evidence_id = (x #>> '{new,evidence_id}')::uuid, confidence = security.pipeline_num_v1('structured_intake.confidence_verified', 0.9), source_requirement_key = 'd74:' || (x #>> '{new,evidence_id}'),
                 status = 'active', last_verified_at = now(), valid_to = null, notes = left(coalesce(q.notes, '') || ' | replaced by the score now printed on the course''s own page (s2321) ' || to_char(now(), 'YYYY-MM-DD'), 1000)
           where q.id = (x #>> '{live,id}')::uuid and q.status = 'withdrawn' returning to_jsonb(q) into v_row;
          if v_row is null or v_row->>'status' <> 'active' then raise exception 'arep:NOT_WRITTEN: % %', x->>'test', coalesce(v_row->>'status', 'a lock, a gate or another writer holds the row'); end if;
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('english', 'admit_now_english_replace', v_row->>'id',
                  jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now_english_replace_v1', 'method', 'row_verified', 'table', 'catalogue.course_english_requirements', 'row_id', v_row->>'id', 'provider_id', v_provider,
                                     'course_id', v_course, 'source_id', v_source, 'reader_job_id', x #> '{new,job_id}', 'write', 'replace', 'test_code', x->>'test', 'quote', x #> '{new,quote}', 'before', (x->'live') - 'test',
                                     'after', v_row - 'notes', 'evidence', jsonb_build_object('id', x #> '{new,evidence_id}', 'sha256', x #> '{new,sha256}', 'url', x #> '{new,url}'), 'reason', v_reason,
                                     'old_out_receipt', (select o.value->'receipt_id' from jsonb_array_elements(v_out->'rows') o where o.value->>'row_id' = v_row->>'id'), 'reversible', true,
                                     'reverse', 'security.admit_now_english_put_back_v1(array[<receipt id>], <reason>, <actor>)', 'decision', 'COORD-S1 release 522 section 3 (Admit-ReplaceChangedEnglishAndEntry)'), auth.uid())
          returning id into v_event;
          insert into pipeline.field_supersessions (field, provider_id, course_id, superseded_row_ids, new_row_id, mode, before, after_evidence_id, quote)
          values ('english', v_provider, v_course, array[(v_row->>'id')::uuid], (v_row->>'id')::uuid, 'in_place', (x->'live') - 'test', (x #>> '{new,evidence_id}')::uuid, x #>> '{new,quote}');
          v_receipts := v_receipts || jsonb_build_object('test', x->>'test', 'row_id', v_row->>'id', 'old_out', (select o.value->'receipt_id' from jsonb_array_elements(v_out->'rows') o where o.value->>'row_id' = v_row->>'id'), 'new_in', v_event);
        end loop;
        v_pub := security.gdam_publish_v1(array[v_course], 'courses', 'english');
        -- both feeds, read back (read only): the new score under its test, with its lowest part; anything else undoes this course. A feed that does not show the course is named and stays
        v_seen := '{}'::jsonb;
        foreach v_name in array array['website', 'zoho'] loop
          begin
            v_feed := case v_name when 'website' then public.website_v3_course(v_key) else public.zoho_v3_course(v_key) end;
          exception when others then raise exception 'arep:CONSUMER_MISMATCH: the % feed gives an error', v_name; end;
          v_list := case when jsonb_typeof(v_feed #> '{item,english_requirements}') = 'array' then v_feed #> '{item,english_requirements}' else '[]'::jsonb end;
          v_seen := v_seen || jsonb_build_object(v_name, case when v_feed is null or v_feed ? 'error' then 'not_in_feed' else 'showing' end);
          if v_seen->>v_name = 'showing' and exists (select 1 from jsonb_array_elements(v_change) z where not exists (
               select 1 from jsonb_array_elements(v_list) f where f.value->>'test_code' = z.value->>'test' and (f.value->>'min_overall_score')::numeric is not distinct from (z.value #>> '{new,overall}')::numeric
                 and (f.value->>'min_band_score')::numeric is not distinct from (select min(b.value::numeric) from jsonb_each_text(z.value #> '{new,components}') b))) then
            raise exception 'arep:CONSUMER_MISMATCH: the % feed does not show the new score', v_name; end if;
        end loop;
        v_why := 'REPLACED';
      end if;
    exception when others then
      get stacked diagnostics v_msg = message_text;
      v_why := case when v_msg like 'arep:%' then split_part(v_msg, ':', 2) else 'WRITE_REFUSED' end; v_receipts := null; v_seen := null;
    end;
    v_rows := v_rows || jsonb_strip_nulls(jsonb_build_object('course_id', v_course, 'provider_id', v_provider, 'outcome', v_why, 'receipts', v_receipts, 'feeds', v_seen, 'detail', left(v_msg, 300),  -- fixed: display width of a refusal message
                'tests', (select jsonb_agg(jsonb_build_object('test', z.value->>'test', 'state', z.value->>'state', 'live_overall', z.value #> '{live,overall_score}', 'live_parts', z.value #> '{live,component_scores}',
                            'new_overall', z.value #> '{new,overall}', 'new_parts', z.value #> '{new,components}', 'quote', z.value #> '{new,quote}', 'evidence_id', z.value #> '{new,evidence_id}')) from jsonb_array_elements(v_cmp) z),
                'not_live', (select jsonb_agg(n.value->>'test_code') from jsonb_array_elements(v_new) n where n.value->>'reason' in ('ROW_VERIFIED', 'IELTS_NOT_PROVED') and not v_live @> jsonb_build_array(jsonb_build_object('test', n.value->>'test_code')))));
  end loop;
  select coalesce(jsonb_object_agg(s.o, s.n), '{}'::jsonb) into v_counts from (select z.value->>'outcome' o, count(*) n from jsonb_array_elements(v_rows) z group by 1) s;
  return jsonb_build_object('route', 'security.admit_now_english_replace_v1', 'preview', p_preview, 'counts', v_counts, 'replaced', coalesce((v_counts->>'REPLACED')::integer, 0), 'rows', v_rows, 'not_reached', to_jsonb(v_left));
end $function$;
comment on function security.admit_now_english_replace_v1(uuid[], text, boolean) is 'CF-247 s2321: compares the live English scores of named courses with the course''s own page and replaces a changed one in one step (old out, new in, two receipts); the same score writes nothing, a failed one leaves the old; a preview unless asked to write; service only.';

-- (2) entry wording
create function security.admit_now_entry_replace_v1(p_courses uuid[], p_reason text, p_preview boolean default true, p_take_out uuid[] default null)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2321: the live entry wording of named courses against the clause now printed on the course's own page; outcomes as in admit_now_english_replace_v1. A course without a signed reading of
-- its clause is asked for once in a writing call (READING_ASKED); the same call later finds it. p_take_out: live rows, by id, that a person decided the clause takes the place of although the
-- page still prints their sentence somewhere else
declare
  v_reason text := left(btrim(coalesce(p_reason, '')), 400); v_max integer := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::integer);  -- fixed: room for the reason in the receipts
  v_secs numeric := greatest(1, security.pipeline_num_v1('admit_now.field_step_seconds', 20)); v_t0 timestamptz := clock_timestamp(); v_none boolean := true; v_aud constant text := 'international';  -- the audience the entry clause writer writes
  v_course uuid; v_provider uuid; v_live jsonb; v_new jsonb; v_why text; v_n integer; v_msg text; v_text text; v_clause text; v_out jsonb; v_in jsonb; v_receipts jsonb; v_state jsonb; v_asked jsonb := '[]'::jsonb;
  v_rows jsonb := '[]'::jsonb; v_counts jsonb; v_left uuid[] := '{}'; g record; v_due integer;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(p_courses) > v_max then raise exception 'INVALID_INPUT: % courses named; at most % in one call (admit_now.entry_courses_per_call)', cardinality(p_courses), v_max using errcode = '22023'; end if;
  for v_course in select distinct z from unnest(p_courses) z where z is not null order by z loop
    if not v_none and extract(epoch from clock_timestamp() - v_t0) >= v_secs then v_left := v_left || v_course; continue; end if;
    v_none := false; v_why := null; v_new := null; v_receipts := null; v_msg := null; v_in := null; v_state := null; v_clause := null;
    begin  -- each course stands alone: what fails here undoes this course only
      if not p_preview then perform pg_advisory_xact_lock(hashtextextended('course_entry:' || v_course::text, 0)); end if;
      select c.provider_id into v_provider from catalogue.courses c where c.id = v_course;
      -- the rows that stand in the way of the clause; a row for another audience and a stored entry rank do not (s2254, s2255)
      select jsonb_agg(to_jsonb(q) order by q.id) into v_live from catalogue.course_entry_requirements q
       where q.course_id = v_course and q.status = 'active' and security.entry_audience_meets_v1(q.audience, v_aud) and q.provenance->>'contract' is distinct from 's2255';
      v_why := case when v_provider is null then 'COURSE_UNKNOWN' when v_live is null then 'NOTHING_LIVE'
                    when exists (select 1 from pipeline.manual_locks m where (m.entity = 'course' and m.entity_id = v_course or m.entity = 'provider' and m.entity_id = v_provider) and m.field in ('entry_requirements', 'all')) then 'MANUAL_LOCK'
                    when exists (select 1 from jsonb_array_elements(v_live) l where l.value->>'country_id' is not null) then 'COUNTRY_ROWS_LIVE' end;
      if v_why is null then
        begin  -- the comparison: always undone
          update catalogue.course_entry_requirements q set status = 'inactive' where q.id in (select (l.value->>'id')::uuid from jsonb_array_elements(v_live) l) and q.status = 'active';
          get diagnostics v_n = row_count;
          if v_n = jsonb_array_length(v_live) then select to_jsonb(p) into v_new from security.admit_now_entry_clause_proofs_v1(array[v_course]) p limit 1; end if;
          raise exception 'arep:COMPARED';
        exception when others then
          get stacked diagnostics v_msg = message_text;
          if v_msg <> 'arep:COMPARED' then raise; end if;
          v_msg := null;
        end;
        if v_new is null then v_why := 'LIVE_ROW_HELD'; elsif v_new->>'reason' <> 'ROW_VERIFIED' then v_why := v_new->>'reason'; end if;
      end if;
      if v_why is null then
        v_clause := regexp_replace(btrim(v_new->>'clause'), '[[:space:]]+', ' ', 'g');
        select regexp_replace(r.output->>'text', '[[:space:]]+', ' ', 'g') into v_text from pipeline.reader_job_results r
         where r.evidence_id = (v_new->>'evidence_id')::uuid and r.route = 'page_text_v1' and r.status = 'ok' order by r.recorded_at desc limit 1;
        -- a row that holds a whole clause is compared as a whole; a row an earlier reader made, by the sentence it was read from. SAME: the clause says it; CHANGED: the page does not print it any more;
        -- PRINTED_ELSEWHERE: the page still prints it, outside the clause, so it is not lost unless its row is named
        select jsonb_agg(jsonb_build_object('row_id', l.value->>'id', 'kind', l.value->>'kind', 'state', o.state, 'named', (l.value->>'id')::uuid = any (coalesce(p_take_out, '{}'::uuid[])),
                 'guard', case when o.state <> 'SAME' then security.admit_now_replace_guard_v1((l.value->>'evidence_id')::uuid, (v_new->>'evidence_id')::uuid) end, 'live', l.value->>'quote') order by l.value->>'id')
          into v_state from jsonb_array_elements(v_live) l
          cross join lateral (select l.value #>> '{provenance,contract}' is not distinct from 's2226' whole) w
          cross join lateral (select regexp_replace(btrim(case when w.whole then l.value->>'description' else l.value->>'quote' end), '[[:space:]]+', ' ', 'g') said) t
          cross join lateral (select case when t.said = v_clause then 'SAME' when position(t.said in v_clause) > 0 then case when w.whole then 'CHANGED' else 'SAME' end
                                          when position(t.said in v_text) > 0 then 'PRINTED_ELSEWHERE' else 'CHANGED' end state) o;
        if not exists (select 1 from jsonb_array_elements(v_state) z where z.value->>'state' = 'CHANGED' or z.value->>'state' = 'PRINTED_ELSEWHERE' and (z.value->>'named')::boolean) then v_why := 'UNCHANGED';
        elsif exists (select 1 from jsonb_array_elements(v_state) z where z.value->>'state' = 'PRINTED_ELSEWHERE' and not (z.value->>'named')::boolean) then v_why := 'STILL_PRINTED_OUTSIDE_CLAUSE';
        else  -- every row that the clause does not say itself must be of the same page
          v_why := (select z.value->>'guard' from jsonb_array_elements(v_state) z where z.value->>'guard' is not null order by 1 limit 1);
          if v_why is null and exists (select 1 from catalogue.course_entry_requirements q where q.course_id = v_course and q.status = 'inactive' and regexp_replace(btrim(q.description), '[[:space:]]+', ' ', 'g') = v_clause
               and (select e.detail->>'actor' from pipeline.admin_control_events e where e.area = 'entry' and e.action = 'course_entry_row_withdraw' and e.target = q.id::text order by e.id desc limit 1) is distinct from 'admit_now_replace') then
            v_why := 'CLAUSE_WITHDRAWN_BEFORE'; end if;
        end if;
      end if;
      if v_why is null and p_preview then v_why := 'WOULD_REPLACE'; end if;
      if v_why is null then
        v_out := security.course_entry_row_withdraw_v1(array(select (l.value->>'id')::uuid from jsonb_array_elements(v_live) l), 'replaced by the clause now printed on the course''s own page (s2321): ' || v_reason,
                                                       'admit_now_replace', (v_new->>'evidence_id')::uuid, null);
        if (v_out->>'withdrawn')::integer <> jsonb_array_length(v_live) then raise exception 'arep:OLD_NOT_TAKEN_OUT: %', left(v_out->>'rows', 200); end if;  -- fixed: display width of a refusal message
        -- the first-fill writer, as it is: it proves the clause again, writes it with its receipt and reads the feeds back
        v_in := security.admit_now_entry_clause_v1(array[v_course], 'replaces ' || jsonb_array_length(v_live) || ' row(s) of an older copy of the page (s2321): ' || v_reason);
        if v_in #>> '{rows,0,outcome}' is distinct from 'ADMITTED' then raise exception 'arep:%: %', coalesce(v_in #>> '{rows,0,outcome}', 'NOT_WRITTEN'), left(v_in #>> '{rows,0,detail}', 200); end if;  -- fixed: display width of a refusal message
        v_receipts := jsonb_build_object('old_out', (select jsonb_agg(o.value->'receipt_id') from jsonb_array_elements(v_out->'rows') o), 'new_in', v_in #> '{rows,0,receipt_id}');
        v_why := 'REPLACED';
      end if;
    exception when others then
      get stacked diagnostics v_msg = message_text;
      v_why := case when v_msg like 'arep:%' then split_part(v_msg, ':', 2) when v_msg like 'aentry:%' then split_part(v_msg, ':', 2) else 'WRITE_REFUSED' end; v_receipts := null; v_in := null;
    end;
    v_rows := v_rows || jsonb_strip_nulls(jsonb_build_object('course_id', v_course, 'provider_id', v_provider, 'outcome', v_why, 'receipts', v_receipts, 'detail', left(v_msg, 300), 'live', v_state, 'clause', v_clause,  -- fixed: display width of a refusal message
                'evidence_id', v_new->'evidence_id', 'row_id', v_in #> '{rows,0,row_id}', 'feeds', case when v_in is not null then jsonb_build_object('v2', v_in #> '{rows,0,consumer_v2}', 'v3', v_in #> '{rows,0,consumer_v3}') end));
  end loop;
  if not p_preview then
    for g in select (z.value->>'provider_id')::uuid provider_id, array_agg((z.value->>'course_id')::uuid order by z.value->>'course_id') ids from jsonb_array_elements(v_rows) z where z.value->>'outcome' = 'NO_SIGNED_READING' group by 1 loop
      v_due := (public.svc_untether_op_requests_v2('entry_clause', g.provider_id, 1, g.ids)->>'due')::integer;
      if coalesce(v_due, 0) = 0 then continue; end if;
      v_asked := v_asked || jsonb_build_object('provider_id', g.provider_id, 'due', v_due, 'request',
                   pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'ops_read', 'operation', 'entry_clause', 'provider_id', g.provider_id, 'limit', least(v_due, 100), 'subjects', to_jsonb(g.ids))));  -- fixed: one call's ceiling
      v_rows := (select jsonb_agg(case when z.value->>'outcome' = 'NO_SIGNED_READING' and z.value->>'provider_id' = g.provider_id::text then z.value || '{"outcome": "READING_ASKED"}'::jsonb else z.value end) from jsonb_array_elements(v_rows) z);
    end loop;
  end if;
  select coalesce(jsonb_object_agg(s.o, s.n), '{}'::jsonb) into v_counts from (select z.value->>'outcome' o, count(*) n from jsonb_array_elements(v_rows) z group by 1) s;
  return jsonb_build_object('route', 'security.admit_now_entry_replace_v1', 'preview', p_preview, 'counts', v_counts, 'replaced', coalesce((v_counts->>'REPLACED')::integer, 0), 'rows', v_rows, 'asked', v_asked, 'not_reached', to_jsonb(v_left));
end $function$;
comment on function security.admit_now_entry_replace_v1(uuid[], text, boolean, uuid[]) is 'CF-247 s2321: compares the live entry wording of named courses with the clause now printed on the course''s own page and replaces a changed one in one step (old rows out, new clause in, each with its receipt); unchanged writes nothing, a failed one leaves the old; a preview unless asked to write; service only.';

-- (3) the old score back
create function security.admit_now_english_put_back_v1(p_receipt_ids bigint[], p_reason text, p_actor text)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2321: undoes a replacement of admit_now_english_replace_v1 by its receipt; the row must still be as that replacement left it
declare v_id bigint; e pipeline.admin_control_events; q catalogue.course_english_requirements; b jsonb; v_after jsonb; v_why text; v_event bigint; v_rows jsonb := '[]'::jsonb; v_courses uuid[] := '{}'; v_pub jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(btrim(coalesce(p_actor, ''))) < 2 then raise exception 'INVALID_INPUT: name who puts it back' using errcode = '22023'; end if;
  if coalesce(cardinality(p_receipt_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the receipts of the replacements' using errcode = '22023'; end if;
  for v_id in select distinct z from unnest(p_receipt_ids) z where z is not null order by z loop
    v_why := null; v_event := null; v_after := null; e := null; q := null;
    select * into e from pipeline.admin_control_events a where a.id = v_id and a.area = 'english' and a.action = 'admit_now_english_replace';
    if e.id is null then v_why := 'NOT_A_REPLACEMENT_RECEIPT';
    else
      perform pg_advisory_xact_lock(hashtextextended('course_english:' || (e.detail->>'course_id'), 0));
      select * into q from catalogue.course_english_requirements x where x.id = e.target::uuid for update;
      b := e.detail->'before';
      if q.id is null or (to_jsonb(q) - 'notes') is distinct from e.detail->'after' then v_why := 'ROW_CHANGED_SINCE';
      else
        update catalogue.course_english_requirements x set overall_score = (b->>'overall_score')::numeric, component_scores = nullif(b->'component_scores', 'null'::jsonb), score_grade = b->>'score_grade', subtest_grades = nullif(b->'subtest_grades', 'null'::jsonb),
               source_id = (b->>'source_id')::uuid, evidence_id = (b->>'evidence_id')::uuid, confidence = (b->>'confidence')::numeric, source_requirement_key = b->>'source_requirement_key', status = 'active',
               last_verified_at = (b->>'last_verified_at')::timestamptz, valid_from = (b->>'valid_from')::date, valid_to = (b->>'valid_to')::date, notes = b->>'notes'
         where x.id = q.id returning to_jsonb(x) into v_after;
        if v_after is null or v_after->>'status' <> 'active' then v_why := 'HELD_BY_A_LOCK';
        else
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('english', 'admit_now_english_put_back', q.id::text, jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now_english_put_back_v1', 'table', 'catalogue.course_english_requirements', 'row_id', q.id, 'provider_id', e.detail->'provider_id',
                    'course_id', q.course_id, 'write', 'put_back', 'corrects_event', v_id, 'before', to_jsonb(q) - 'notes', 'after', v_after - 'notes', 'reason', btrim(p_reason), 'actor', btrim(p_actor)), auth.uid()) returning id into v_event;
          v_courses := v_courses || q.course_id;
        end if;
      end if;
    end if;
    v_rows := v_rows || jsonb_strip_nulls(jsonb_build_object('receipt_id', v_id, 'row_id', q.id, 'put_back', v_event is not null, 'event_id', v_event, 'why', v_why));
  end loop;
  if cardinality(v_courses) > 0 then v_pub := security.gdam_publish_v1(array(select distinct z from unnest(v_courses) z), 'courses', 'english'); end if;
  return jsonb_build_object('route', 'security.admit_now_english_put_back_v1', 'put_back', cardinality(v_courses), 'rows', v_rows, 'publish', v_pub);
end $function$;
comment on function security.admit_now_english_put_back_v1(bigint[], text, text) is 'CF-247 s2321: puts the old English score back by the receipt of its replacement (admit_now_english_replace); refuses a row that changed since; the score taken back is not written again by the replacement; service only.';

-- (4) a named course is read again, also when it has a live entry wording
do $edit$
declare r record; d text;
begin
  for r in select * from (values
    ('security.untether_entry_clause_requests_v1(uuid)', $a$     and not exists (select 1 from catalogue.course_entry_requirements q2 where q2.course_id = c.id and q2.status = 'active' and security.entry_audience_meets_v1(q2.audience, 'international')
                        and q2.provenance ->> 'contract' is distinct from 's2255')$a$, $b$     and (c.id::text = any (string_to_array(coalesce(current_setting('cf.entry_named', true), ''), ','))  -- CF-247 s2321: a course the caller names, to compare its live wording
       or not exists (select 1 from catalogue.course_entry_requirements q2 where q2.course_id = c.id and q2.status = 'active' and security.entry_audience_meets_v1(q2.audience, 'international')
                        and q2.provenance ->> 'contract' is distinct from 's2255'))$b$),
    ('public.svc_untether_op_requests_v2(text,uuid,integer,uuid[])', $a$  with due as materialized ($a$, $b$  perform set_config('cf.entry_named', array_to_string(p_subjects, ','), true);  -- CF-247 s2321: for this transaction
  with due as materialized ($b$)) v(f, a, b) loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2321: the place in % is not found exactly once', r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

revoke all on function security.admit_now_replace_guard_v1(uuid, uuid), security.admit_now_english_replace_v1(uuid[], text, boolean), security.admit_now_entry_replace_v1(uuid[], text, boolean, uuid[]), security.admit_now_english_put_back_v1(bigint[], text, text) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.admit_now_replace_guard_v1', 'L4 admit', 'Admission', 'Whether a live value gives way to one read from another copy of the same page', 'active', '{}'::text[], 's2321', 'COORD-S1 release 522 section 3'),
  ('function', 'security.admit_now_english_replace_v1', 'L4 admit', 'Admission', 'Named courses: a changed English score replaces the live one in one step, two receipts', 'active', '{}'::text[], 's2321', 'COORD-S1 release 522 section 3'),
  ('function', 'security.admit_now_entry_replace_v1', 'L4 admit', 'Admission', 'Named courses: a changed entry wording replaces the live one in one step, two receipts', 'active', '{}'::text[], 's2321', 'COORD-S1 release 522 section 3'),
  ('function', 'security.admit_now_english_put_back_v1', 'L4 admit', 'Admission', 'The old English score back, by the receipt of its replacement', 'active', '{}'::text[], 's2321', 'COORD-S1 release 522 section 3')
on conflict do nothing;

do $post$
declare v text;
begin
  foreach v in array string_to_array('security.admit_now_english_replace_v1(uuid[],text,boolean) security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[]) security.admit_now_english_put_back_v1(bigint[],text,text)', ' ') loop
    if has_function_privilege('anon', v, 'execute') or has_function_privilege('authenticated', v, 'execute') then raise exception 's2321 read-back: % is open to a caller without the service role', v; end if;
  end loop;
  if (select count(*) from pg_proc p where p.oid in ('security.untether_entry_clause_requests_v1(uuid)'::regprocedure, 'public.svc_untether_op_requests_v2(text,uuid,integer,uuid[])'::regprocedure) and p.prosrc like '%cf.entry_named%') <> 2 then
    raise exception 's2321 read-back: a named course is not read again'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2321.cron') then raise exception 's2321 read-back: the active jobs changed'; end if;
end $post$;
