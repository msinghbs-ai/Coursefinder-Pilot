-- Guards: CF-247 s2321 Admit-ReplaceChangedEnglishAndEntry (UPDATE-CYCLE-V743.md section 7, test lines 5, 7 and 8), the English half; the entry wording is s2321_admit_replace_changed_entry.sql. Run after its own migration, then rolled back.
-- Courses are picked at run time. An old score is made inside the test from the live one; the page of record and its readings are as they are.
--   (A) neither route is open to a caller without the service role; without a word both are a preview, and a preview writes nothing;
--   (B) line 7: an unchanged page writes nothing: no row, no receipt, no reading date;
--   (C) line 5, English: a changed score replaces the old one in one step with two receipts; both feeds show the new one alone; the other tests of the course are not touched; the old one goes
--       back by the receipt, and the score taken back is not written again;
--   (D) line 8, English: a feed that shows something else, or a live test that is not proved beside a changed IELTS, leaves the old score live, byte for byte, without a receipt;
--   (E) a score of another document, of the same copy, of a newer copy, a person's, and a locked one are held by name;
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; r jsonb; d jsonb; x record; v_pool uuid[]; v_ids uuid[]; v_c uuid; v_old jsonb; v_all jsonb; v_was jsonb; v_ev bigint; v_sup bigint; v_key text; v_def text;
  v_ielts uuid := (select id from ref.english_tests where code = 'IELTS'); v_row uuid; v_doc uuid; v_rec bigint; f text;
begin
  -- (A)
  foreach f in array string_to_array('security.admit_now_english_replace_v1(uuid[],text,boolean) security.admit_now_entry_replace_v1(uuid[],text,boolean,uuid[]) security.admit_now_english_put_back_v1(bigint[],text,text)', ' ') loop
    if has_function_privilege('authenticated', f, 'execute') or has_function_privilege('anon', f, 'execute') then raise exception '(A) % is open', f; end if;
  end loop;

  -- (B) courses with a machine-read score from an older copy of the page they are bound to
  v_pool := array(select c.id from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' join pipeline.evidence_artifacts b on b.id = g.evidence_id
      join catalogue.course_english_requirements q on q.course_id = c.id and q.status = 'active' and q.source_requirement_key like 'd74:%' join pipeline.evidence_artifacts o on o.id = q.evidence_id
      join pipeline.mapping_module_state m on m.provider_id = c.provider_id and m.module = 'english' and m.active_version is not null
     where c.lifecycle_status = 'active' and o.content_hash <> b.content_hash and o.captured_at < b.captured_at group by c.id order by count(*) desc, c.id limit 6);
  if cardinality(v_pool) < 2 then raise exception 's2321 setup: % courses', cardinality(v_pool); end if;
  select max(id) into v_ev from pipeline.admin_control_events; select max(id) into v_sup from pipeline.field_supersessions;
  select jsonb_agg(to_jsonb(q) order by q.id) into v_all from catalogue.course_english_requirements q where q.course_id = any (v_pool);
  r := security.admit_now_english_replace_v1(v_pool, 'rolled-back test s2321', false);
  v_ids := array(select (z.value->>'course_id')::uuid from jsonb_array_elements(r->'rows') z where z.value->>'outcome' = 'UNCHANGED' order by jsonb_array_length(z.value->'tests') desc, z.value->>'course_id');
  v_say := v_say || format('English, %s live courses: %s, %s not reached', cardinality(v_pool), r->'counts', jsonb_array_length(r->'not_reached'));
  if cardinality(v_ids) < 1 then raise exception '(B) no unchanged course: %', left(r::text, 1500); end if;
  if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_english_requirements q where q.course_id = any (v_ids)) is distinct from
     (select jsonb_agg(z.value order by z.value->>'id') from jsonb_array_elements(v_all) z where (z.value->>'course_id')::uuid = any (v_ids)) then raise exception '(B) an unchanged course was written'; end if;
  if exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.area = 'english' and (e.detail->>'course_id')::uuid = any (v_ids)) then raise exception '(B) an unchanged course has a receipt'; end if;

  -- (C) the live IELTS score of one course becomes an older one, half a band lower
  v_c := v_ids[1]; select stable_key into v_key from catalogue.courses where id = v_c;
  update catalogue.course_english_requirements q set overall_score = q.overall_score - 0.5, component_scores = (select jsonb_object_agg(b.key, to_jsonb(b.value::numeric - 0.5)) from jsonb_each_text(q.component_scores) b) where q.course_id = v_c and q.english_test_id = v_ielts and q.status = 'active' returning q.id into v_row;
  select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_english_requirements q where q.course_id = v_c;
  select max(id) into v_ev from pipeline.admin_control_events;
  r := security.admit_now_english_replace_v1(array[v_c], 'rolled-back test s2321');
  if r->>'preview' <> 'true' or r #>> '{rows,0,outcome}' <> 'WOULD_REPLACE' then raise exception '(C) the preview: %', left(r::text, 1500); end if;
  if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_english_requirements q where q.course_id = v_c) is distinct from v_was or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.detail->>'course_id' = v_c::text) then raise exception '(A) the preview wrote'; end if;

  -- (D) a feed that shows something else: the old score stays
  v_def := pg_get_functiondef('public.website_v3_course(text)'::regprocedure);
  execute regexp_replace(v_def, 'AS \$function\$.*\$function\$', $z$AS $function$ begin return '{"item":{"english_requirements":[{"test_code":"IELTS","min_overall_score":1,"min_band_score":1}]}}'::jsonb; end $function$$z$);
  r := security.admit_now_english_replace_v1(array[v_c], 'rolled-back test s2321', false);
  if r #>> '{rows,0,outcome}' <> 'CONSUMER_MISMATCH' then raise exception '(D) the failed new score: %', left(r::text, 1500); end if;
  if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_english_requirements q where q.course_id = v_c) is distinct from v_was or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.detail->>'course_id' = v_c::text) then
    raise exception '(D) the old score did not stay as it was'; end if;
  execute v_def;
  if md5(pg_get_functiondef('public.website_v3_course(text)'::regprocedure)) <> md5(v_def) then raise exception '(D) the feed is not back'; end if;
  -- a live test that the page does not print beside a changed IELTS
  begin
    insert into catalogue.course_english_requirements (course_id, english_test_id, overall_score, component_scores, source_id, evidence_id, confidence, source_requirement_key, status)
    select v_c, t.id, q.overall_score, q.component_scores, q.source_id, q.evidence_id, q.confidence, 'test:' || t.code, 'active' from catalogue.course_english_requirements q cross join ref.english_tests t
     where q.id = v_row and not exists (select 1 from catalogue.course_english_requirements o where o.course_id = v_c and o.english_test_id = t.id) and t.code not in ('PTE', 'TOEFL_IBT', 'OET') order by t.code limit 1;
    r := security.admit_now_english_replace_v1(array[v_c], 'rolled-back test s2321', false);
    if r #>> '{rows,0,outcome}' <> 'OTHER_TESTS_NOT_PROVED' then raise exception '(D) another live test: %', left(r::text, 1500); end if;
    raise exception 's2321 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;

  -- (E) held by name
  select a.id into v_doc from pipeline.evidence_artifacts a join pipeline.evidence_artifacts o on o.id = (v_was #>> '{0,evidence_id}')::uuid where a.id in (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = any (v_pool) and g.course_id <> v_c) and a.source_url <> o.source_url limit 1;
  for x in select * from (values ('LIVE_FROM_ANOTHER_DOCUMENT'), ('SAME_COPY_READ_DIFFERENTLY'), ('LIVE_FROM_NEWER_COPY'), ('LIVE_SET_BY_A_PERSON'), ('MANUAL_LOCK')) k(want) loop
    begin
      case x.want
        when 'LIVE_FROM_ANOTHER_DOCUMENT' then update catalogue.course_english_requirements q set evidence_id = v_doc where q.id = v_row;
        when 'SAME_COPY_READ_DIFFERENTLY' then update catalogue.course_english_requirements q set evidence_id = (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = v_c and g.status = 'bound' order by g.bound_at desc nulls last limit 1) where q.id = v_row;
        when 'LIVE_FROM_NEWER_COPY' then update pipeline.evidence_artifacts a set captured_at = now() where a.id = (select q.evidence_id from catalogue.course_english_requirements q where q.id = v_row);
        when 'LIVE_SET_BY_A_PERSON' then update catalogue.course_english_requirements q set source_requirement_key = 'l4:test' where q.id = v_row;
        else insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', v_c, 'english', 'value'); end case;
      r := security.admit_now_english_replace_v1(array[v_c], 'rolled-back test s2321', false);
      if r #>> '{rows,0,outcome}' <> x.want then raise exception '(E) %: %', x.want, left(r::text, 1500); end if;
      raise exception 's2321 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;

  -- (C) and now for good
  r := security.admit_now_english_replace_v1(array[v_c], 'rolled-back test s2321', false);
  if r #>> '{rows,0,outcome}' <> 'REPLACED' or jsonb_array_length(r #> '{rows,0,receipts}') <> 1 then raise exception '(C) the changed score: %', left(r::text, 1500); end if;
  v_rec := (r #>> '{rows,0,receipts,0,new_in}')::bigint;
  select z.value into v_old from jsonb_array_elements(v_was) z where z.value->>'id' = v_row::text;
  if not exists (select 1 from catalogue.course_english_requirements q where q.id = v_row and q.status = 'active' and q.overall_score = (v_old->>'overall_score')::numeric + 0.5 and q.evidence_id::text <> v_old->>'evidence_id') then raise exception '(C) the row'; end if;
  if (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.area = 'english' and e.target = v_row::text) <> 2
     or not exists (select 1 from pipeline.admin_control_events e where e.id = (r #>> '{rows,0,receipts,0,old_out}')::bigint and e.action = 'course_english_row_withdraw' and e.detail->'before' = v_old)
     or not exists (select 1 from pipeline.admin_control_events e where e.id = v_rec and e.action = 'admit_now_english_replace' and e.detail->'before' = v_old and e.detail->>'contract' = 'pilot_write_v1') then raise exception '(C) the two receipts'; end if;
  if (select count(*) from pipeline.field_supersessions s where s.id > v_sup and s.course_id = v_c and s.before = v_old) <> 1 then raise exception '(C) the old values are not kept'; end if;
  if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_english_requirements q where q.course_id = v_c and q.id <> v_row) is distinct from (select jsonb_agg(z.value order by z.value->>'id') from jsonb_array_elements(v_was) z where z.value->>'id' <> v_row::text) then raise exception '(C) another test of the course was written'; end if;
  foreach d in array array[public.website_v3_course(v_key), public.zoho_v3_course(v_key)] loop
    if (select count(*) from jsonb_array_elements(d #> '{item,english_requirements}') z where z.value->>'test_code' = 'IELTS') <> 1
       or not exists (select 1 from jsonb_array_elements(d #> '{item,english_requirements}') z where z.value->>'test_code' = 'IELTS' and (z.value->>'min_overall_score')::numeric = (v_old->>'overall_score')::numeric + 0.5) then raise exception '(C) a feed: %', d #> '{item,english_requirements}'; end if;
  end loop;
  r := security.admit_now_english_replace_v1(array[v_c], 'rolled-back test s2321', false);
  if r #>> '{rows,0,outcome}' <> 'UNCHANGED' then raise exception '(C) a second run: %', left(r::text, 1500); end if;
  r := security.admit_now_english_put_back_v1(array[v_rec], 'rolled-back test s2321', 'test');
  if r->>'put_back' <> '1' or (select to_jsonb(q) from catalogue.course_english_requirements q where q.id = v_row) is distinct from v_old then raise exception '(C) the old score back: %', r; end if;
  r := security.admit_now_english_replace_v1(array[v_c], 'rolled-back test s2321', false);
  if r #>> '{rows,0,outcome}' <> 'PUT_BACK_BEFORE' then raise exception '(C) after it was put back: %', left(r::text, 1500); end if;
  if (security.admit_now_english_put_back_v1(array[v_rec], 'rolled-back test s2321', 'test')) #>> '{rows,0,why}' <> 'ROW_CHANGED_SINCE' then raise exception '(C) put back twice'; end if;
  v_say := v_say || format('one IELTS score of %s live tests replaced with receipts, both feeds, put back', jsonb_array_length(v_was));

  raise exception 'CF-DBTEST-PASSED s2321 English: %; % s', array_to_string(v_say, '; '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
