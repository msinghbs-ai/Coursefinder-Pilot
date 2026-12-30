-- Guards: CF-247 s2321 Admit-ReplaceChangedEnglishAndEntry (UPDATE-CYCLE-V743.md section 7, test lines 5, 7 and 8). Run after its own migration, then rolled back.
-- Courses are picked at run time. An old score is made inside the test from the live one (the page of record is as it is); the old entry wordings are the real ones, live today from copies of
-- November. The container is not called: where a course has no signed reading of its entry clause, the test stores one made from the course's own stored page text ("invented" below).
--   (A) neither route is open to a caller without the service role; without a word both are a preview, and a preview writes nothing;
--   (B) line 7: an unchanged page writes nothing: no row, no receipt, no reading date;
--   (C) line 5, English: a changed score replaces the old one in one step with two receipts; both feeds show the new one alone; the other tests of the course are not touched; the old one goes
--       back by the receipt, and the score taken back is not written again;
--   (D) line 8, English: a feed that shows something else, or a live test that is not proved beside a changed IELTS, leaves the old score live, byte for byte, without a receipt;
--   (E) a score of another document, of the same copy, of a newer copy, a person's, and a locked one are held by name;
--   (F) line 5, entry wording: asked for once by name; then old rows out and the new clause in, one step, each with its receipt; both feeds show the clause; again: unchanged;
--   (G) line 8, entry wording: a feed that shows something else, and a course whose clause is not read, leave the old rows live, byte for byte, without a receipt.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; r jsonb; d jsonb; x record; y record; v_pool uuid[]; v_ids uuid[]; v_c uuid; v_c2 uuid; v_old jsonb; v_all jsonb; v_was jsonb; v_ev bigint; v_sup bigint; v_n int; v_key text; v_def text; v_def2 text;
  v_ielts uuid := (select id from ref.english_tests where code = 'IELTS'); v_row uuid; v_doc uuid; v_txt text; v_at int; v_end int; v_p uuid; v_code text := coalesce(security.reader_build_image_code_v1(), security.reader_build_intended_v1()->>'build'); v_rec bigint; f text;
begin
  -- (A)
  foreach f in array string_to_array('security.admit_now_english_replace_v1(uuid[],text,boolean) security.admit_now_entry_replace_v1(uuid[],text,boolean) security.admit_now_english_put_back_v1(bigint[],text,text)', ' ') loop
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
  v_def := pg_get_functiondef('public.zoho_v3_course(text)'::regprocedure);
  begin
    execute $z$create or replace function public.zoho_v3_course(p_course text) returns jsonb language sql stable security definer set search_path to '' as 'select ''{"item":{"english_requirements":[{"test_code":"IELTS","min_overall_score":1,"min_band_score":1}]}}''::jsonb'$z$;
  exception when others then  -- the parameter has another name: the same body under it
    execute regexp_replace(v_def, 'AS \$function\$.*\$function\$', $z$AS $function$ begin return '{"item":{"english_requirements":[{"test_code":"IELTS","min_overall_score":1,"min_band_score":1}]}}'::jsonb; end $function$$z$);
  end;
  r := security.admit_now_english_replace_v1(array[v_c], 'rolled-back test s2321', false);
  if r #>> '{rows,0,outcome}' <> 'CONSUMER_MISMATCH' then raise exception '(D) the failed new score: %', left(r::text, 1500); end if;
  if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_english_requirements q where q.course_id = v_c) is distinct from v_was or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.detail->>'course_id' = v_c::text) then
    raise exception '(D) the old score did not stay as it was'; end if;
  execute v_def;
  if md5(pg_get_functiondef('public.zoho_v3_course(text)'::regprocedure)) <> md5(v_def) then raise exception '(D) the feed is not back'; end if;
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
        else insert into pipeline.manual_locks (entity, entity_id, field) values ('course', v_c, 'english'); end case;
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

  -- (F) courses whose bound page no longer prints a sentence that a live entry row was read from
  select k.provider_id into v_p from (select o.answer #>> '{result,course}' cid, c.provider_id from pipeline.untether_op_answers o join catalogue.courses c on c.id = nullif(o.answer #>> '{result,course}', '')::uuid where o.operation = 'entry_clause') k group by 1 order by count(*) desc limit 1;
  v_pool := array(select z.id from (select c.id, bool_or(position(regexp_replace(btrim(q.quote), '[[:space:]]+', ' ', 'g') in t.txt) = 0) gone from catalogue.courses c join pipeline.mapping_module_state ms on ms.provider_id = c.provider_id and ms.module = 'english'
        join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' join pipeline.evidence_artifacts b on b.id = g.evidence_id
        join catalogue.course_entry_requirements q on q.course_id = c.id and q.status = 'active' and security.entry_audience_meets_v1(q.audience, 'international') join pipeline.evidence_artifacts o on o.id = q.evidence_id
        cross join lateral (select regexp_replace(w.output->>'text', '[[:space:]]+', ' ', 'g') txt from pipeline.reader_job_results w where w.evidence_id = b.id and w.route = 'page_text_v1' and w.status = 'ok' order by w.recorded_at desc limit 1) t
       where c.lifecycle_status = 'active' and c.provider_id in (select p2.id from catalogue.providers p2 where security.untether_entry_clause_keys_v1(p2.id) is not null and p2.id in (select m2.provider_id from pipeline.mapping_module_state m2 where m2.module = 'english' and m2.active_version is not null))
         and rtrim(split_part(o.source_url, '#', 1), '/') = rtrim(split_part(b.source_url, '#', 1), '/') and o.captured_at < b.captured_at group by c.id) z where z.gone order by z.id limit 40);  -- fixed: the time limit
  v_say := v_say || format('entry wording: %s courses whose page no longer prints a live sentence', cardinality(v_pool));
  v_ids := '{}';
  for x in select u.id, c.provider_id, c.course_code from unnest(v_pool) u(id) join catalogue.courses c on c.id = u.id order by (exists (select 1 from jsonb_array_elements(public.svc_untether_op_requests_v2('entry_clause', c.provider_id, 1, array[u.id])->'requests'))) desc, u.id limit 8 loop
    select max(id) into v_ev from pipeline.admin_control_events;
    select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_entry_requirements q where q.course_id = x.id;
    r := security.admit_now_entry_replace_v1(array[x.id], 'rolled-back test s2321', false);
    if r #>> '{rows,0,outcome}' = 'READING_ASKED' and cardinality(v_ids) < 3 then
      -- (G) not read yet: nothing is written, and the request names this course alone
      if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_entry_requirements q where q.course_id = x.id) is distinct from v_was then raise exception '(G) written before the reading'; end if;
      select convert_from(q.body, 'utf8')::jsonb into d from net.http_request_queue q where q.id = (r #>> '{asked,0,request}')::bigint;
      if d->'subjects' is distinct from jsonb_build_array(x.id) or d->>'operation' <> 'entry_clause' then raise exception '(F) the request: %', d; end if;
      -- the answer comes: an invented signed reading, the lines between the page's own headings
      for y in select q.value v from jsonb_array_elements(public.svc_untether_op_requests_v2('entry_clause', x.provider_id, 100, array[x.id])->'requests') q loop
        v_txt := y.v->>'text'; v_at := position(chr(10) || 'Academic entry requirements' || chr(10) in v_txt);
        if v_at > 0 then v_at := v_at + length('Academic entry requirements') + 1; v_end := v_at + position(chr(10) || 'English' in substr(v_txt, v_at + 1)) - 1; else v_at := position(' ' in v_txt); v_end := v_at + 120; end if;
        if v_end <= v_at then v_end := v_at + 120; end if;
        d := public.svc_untether_op_answer_store_v1('entry_clause', (y.v->>'evidence_id')::uuid, y.v->'ref', jsonb_build_object('ok', true, 'op', 'entry_clause', 'build', v_code, 'signature', repeat('a', 64), 'unbacked_values', '[]'::jsonb,
               'evidence_sha256', y.v #>> '{ref,copy}', 'request', jsonb_build_object('evidence_id', y.v->>'evidence_id'), 'result', jsonb_build_object('hold', null, 'span', 's1', 'course', x.id, 'lines', 1),
               'spans', jsonb_build_array(jsonb_build_object('id', 's1', 'start', v_at, 'end', v_end, 'text', substr(v_txt, v_at + 1, v_end - v_at)))), 's2321 test');
        if d->>'stored' <> 'true' then raise exception 's2321 setup: the invented reading: %', d; end if;
      end loop;
      r := security.admit_now_entry_replace_v1(array[x.id], 'rolled-back test s2321', true);
      v_say := v_say || format('%s %s', x.course_code, r #>> '{rows,0,outcome}');
      if r #>> '{rows,0,outcome}' = 'WOULD_REPLACE' then v_ids := v_ids || x.id; end if;
    else v_say := v_say || format('%s %s', x.course_code, r #>> '{rows,0,outcome}'); end if;
    exit when cardinality(v_ids) >= 3 or extract(epoch from clock_timestamp() - v_t0) > 75;  -- fixed: the time limit
  end loop;
  if cardinality(v_ids) < 1 then raise exception '(F) no course to replace: %', array_to_string(v_say, '; '); end if;

  v_c2 := v_ids[1]; select max(id) into v_ev from pipeline.admin_control_events;
  select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_entry_requirements q where q.course_id = v_c2;
  -- (G) a feed that shows something else: the old rows stay
  v_def := pg_get_functiondef('public.website_v3_course(text)'::regprocedure);
  execute regexp_replace(v_def, 'AS \$function\$.*\$function\$', case when v_def ~ 'LANGUAGE sql' then $z$AS $function$ select '{"item":{"entry":{"requirements_note":"something else"}}}'::jsonb $function$$z$
                                                              else $z$AS $function$ begin return '{"item":{"entry":{"requirements_note":"something else"}}}'::jsonb; end $function$$z$ end);
  r := security.admit_now_entry_replace_v1(array[v_c2], 'rolled-back test s2321', false);
  if r #>> '{rows,0,outcome}' <> 'CONSUMER_MISMATCH' then raise exception '(G) the failed new clause: %', left(r::text, 1500); end if;
  if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_entry_requirements q where q.course_id = v_c2) is distinct from v_was or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.detail->>'course_id' = v_c2::text) then
    raise exception '(G) the old wording did not stay as it was'; end if;
  execute v_def;

  -- (F) for good
  r := security.admit_now_entry_replace_v1(v_ids, 'rolled-back test s2321', false);
  if (r->>'replaced')::int <> cardinality(v_ids) then raise exception '(F) the changed wording: %', left(r::text, 1800); end if;
  for x in select (z.value->>'course_id')::uuid cid, z.value v from jsonb_array_elements(r->'rows') z loop
    if (select count(*) from catalogue.course_entry_requirements q where q.course_id = x.cid and q.status = 'active' and security.entry_audience_meets_v1(q.audience, 'international') and q.provenance->>'contract' is distinct from 's2255') <> 1
       or not exists (select 1 from catalogue.course_entry_requirements q where q.id = (x.v->>'row_id')::uuid and q.status = 'active' and regexp_replace(btrim(q.description), '[[:space:]]+', ' ', 'g') = x.v->>'clause') then raise exception '(F) the rows of %', x.cid; end if;
    if (select count(*) from pipeline.admin_control_events e where e.id in (select z.value::text::bigint from jsonb_array_elements(x.v #> '{receipts,old_out}') z) and e.action = 'course_entry_row_withdraw' and e.detail->>'course_id' = x.cid::text) <> jsonb_array_length(x.v->'live')
       or not exists (select 1 from pipeline.admin_control_events e where e.id = (x.v #>> '{receipts,new_in}')::bigint and e.action = 'course_entry_clause_submit' and e.target = x.v->>'row_id') then raise exception '(F) the receipts of %', x.cid; end if;
    select stable_key into v_key from catalogue.courses where id = x.cid;
    foreach d in array array[public.website_v3_course(v_key), public.zoho_v3_course(v_key)] loop
      if not d ? 'error' and regexp_replace(btrim(d #>> '{item,entry,requirements_note}'), '[[:space:]]+', ' ', 'g') is distinct from x.v->>'clause' then raise exception '(F) a feed of %: %', x.cid, d #> '{item,entry}'; end if;
    end loop;
  end loop;
  v_say := v_say || format('%s entry wordings replaced (%s old rows out): "%s"', r->>'replaced', (select sum(jsonb_array_length(z.value->'live')) from jsonb_array_elements(r->'rows') z), left(r #>> '{rows,0,clause}', 160));
  select max(id) into v_ev from pipeline.admin_control_events;
  r := security.admit_now_entry_replace_v1(v_ids, 'rolled-back test s2321', false);
  if (r #>> '{counts,UNCHANGED}')::int is distinct from cardinality(v_ids) or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and (e.detail->>'course_id')::uuid = any (v_ids)) then raise exception '(F) a second run: %', left(r::text, 1500); end if;
  raise exception 'CF-DBTEST-PASSED s2321: %; % s', array_to_string(v_say, '; '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
