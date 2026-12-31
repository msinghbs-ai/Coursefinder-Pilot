-- Guards: CF-247 s2332 AdmitNow-EnglishFromPolicy (COORD-S1 releases 549 and 556). Run after its own migration, then rolled back. The university, its courses and the policy wording are picked at run time. The English block
-- is written inside the test on the versions its pages were read with; the container's answers are made in the test in the operation's own form and stored through the service's own store (the operation itself is proved in
-- the contract spec and on stored pages).
--   (A) nothing is open to a caller without the service role; without a word a call is a preview, and a preview writes nothing; without a signed answer nothing is proved;
--   (B) named courses whose own page prints no score get the policy's: one row and one receipt each, shown as university policy in both feeds; a second call writes nothing; a held sibling does not stop a valid one;
--   (C) the row goes back by today's withdrawal route, and the score taken back is not written again.
--   The refusals are s2332_english_policy_block.sql and s2332_english_policy_readings.sql, the replacing is s2332_english_policy_replace.sql, a test beside the live ones s2332_english_add_tests.sql.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

-- the test's own container: answers every reading that is due for one university, as p_say says; it goes with the rollback
create function security.s2332_answers(p_provider uuid, p_say jsonb default '{}'::jsonb) returns jsonb language plpgsql set search_path to '' as $m$
declare r record; v_build text := security.reader_build_intended_v1()->>'build'; a jsonb; q text; f text; n text[]; v_at integer; v_len integer; v_out jsonb := '{}'::jsonb; v_s jsonb; k text;
begin
  for r in select * from security.untether_op_cases_v1('english_policy', p_provider) x where not exists (select 1 from pipeline.untether_op_answers z where z.operation = 'english_policy' and z.copy_digest = x.ref->>'copy' and z.registration = x.ref->>'registration' and z.rule_set_version = x.ref->>'rules' and z.reader_build = v_build) loop
    if p_say ? 'skip' and p_say->>'skip' = r.evidence_id::text then continue; end if;
    a := jsonb_build_object('ok', true, 'op', 'english_policy', 'op_version', 1, 'evidence_sha256', r.ref->>'copy', 'build', v_build, 'request', jsonb_build_object('evidence_id', r.evidence_id), 'signature', repeat('a', 64), 'unbacked_values', '[]'::jsonb);
    if r.input->>'ask' = 'own_page' then
      a := a || case when p_say ? r.intake_id::text then jsonb_build_object('spans', jsonb_build_array(jsonb_build_object('id', 'found', 'start', 0, 'end', 3, 'text', left(r.printed, 3))), 'result', jsonb_build_object('ask', 'own_page', 'hold', p_say->>r.intake_id::text, 'detail', jsonb_build_object('span', 'found')))
                     else jsonb_build_object('spans', '[]'::jsonb, 'result', jsonb_build_object('ask', 'own_page', 'hold', null, 'clear', true)) end;
    else
      f := r.input #>> '{quote,0}'; q := r.input #>> array['quote', (jsonb_array_length(r.input->'quote') - 1)::text]; v_at := strpos(r.printed, f); v_len := strpos(substr(r.printed, greatest(v_at, 1)), q) + length(q) - 1;
      n := array(select x[1] from regexp_matches(q, '([0-9]+(?:[.][0-9]+)?)', 'g') x);
      if p_say ? 'plus' and p_say->>'plus' = r.evidence_id::text then n[1] := (n[1]::numeric + 1)::text; end if;
      k := case when p_say ? 'hold' then p_say->>'hold' when v_at = 0 or v_len < length(q) then 'QUOTE_NOT_ON_COPY' when cardinality(n) <> 2 then 'QUOTE_SCORE_NOT_READ' end;
      if k is not null then a := a || jsonb_build_object('spans', '[]'::jsonb, 'result', jsonb_build_object('ask', 'score', 'hold', k, 'detail', '{}'::jsonb));
      else
        v_s := jsonb_build_array(jsonb_build_object('id', 'passage', 'start', v_at - 1, 'end', v_at - 1 + v_len, 'text', substr(r.printed, v_at, v_len)), jsonb_build_object('id', 'overall', 'text', n[1]), jsonb_build_object('id', 'listening', 'text', n[2]), jsonb_build_object('id', 'reading', 'text', n[2]), jsonb_build_object('id', 'speaking', 'text', n[2]))
               || case when p_say ? 'omit' then '[]'::jsonb else jsonb_build_array(jsonb_build_object('id', 'writing', 'text', n[2])) end;
        a := a || jsonb_build_object('spans', v_s, 'result', jsonb_build_object('ask', 'score', 'hold', null, 'test', r.input->>'test', 'overall', n[1]::numeric, 'components', jsonb_build_object('listening', n[2]::numeric, 'reading', n[2]::numeric, 'speaking', n[2]::numeric, 'writing', n[2]::numeric), 'span', 'passage', 'year', r.input->'year', 'audience', true));
      end if;
    end if;
    v_s := public.svc_untether_op_answer_store_v1('english_policy', r.evidence_id, r.ref, a, 'rolled-back test s2332'); k := coalesce(v_s->>'reason', 'STORED'); v_out := v_out || jsonb_build_object(k, coalesce((v_out->>k)::integer, 0) + 1);
  end loop;
  return v_out;
end $m$;

do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; r jsonb; x record; f text; v_p uuid; v_ver integer; v_vers integer[]; v_ids uuid[]; v_c uuid; v_doc uuid; v_txt text; m text[]; b0 jsonb; b jsonb; v_ev bigint; v_n integer; v_row uuid; v_rec jsonb;
  v_ielts uuid := (select id from ref.english_tests where code = 'IELTS'); v_pte uuid := (select id from ref.english_tests where code = 'PTE'); v_key text; v_w jsonb; v_def text; v_got text; v_other uuid; v_seen text[] := '{}'; v_own uuid; v_year integer := security.d74_reporting_year_v1(); v_was jsonb; v_np uuid; v_ans jsonb; v_src uuid;
begin
  -- (A)
  for x in select p.oid::regprocedure::text fn from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and p.proname ~ 'english_policy|english_from_policy|english_add_|signed_page_text_v1' loop
    if has_function_privilege('authenticated', x.fn, 'execute') or has_function_privilege('anon', x.fn, 'execute') then raise exception '(A) % is open', x.fn; end if;
  end loop;

  -- a university with a switched-on English block, a policy copy that states an IELTS minimum in two sentences, and courses without a score on their own page
  for x in select s.provider_id, s.active_version, d.id doc, d.content_hash from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
            cross join lateral jsonb_array_elements(case when jsonb_typeof(v.mapping->'english'->'evidence') = 'array' then v.mapping->'english'->'evidence' else '[]'::jsonb end) e join pipeline.evidence_artifacts a on a.id = (e.value->>'id')::uuid
            join pipeline.evidence_artifacts d on lower(d.source_url) = lower(a.source_url) and d.storage_path is not null and exists (select 1 from security.signed_page_text_v1(d.id, d.content_hash))
           where s.module = 'english' and pg_input_is_valid(e.value->>'id', 'uuid') order by s.provider_id, d.captured_at desc loop
    select txt into v_txt from security.signed_page_text_v1(x.doc, x.content_hash);
    m := regexp_match(v_txt, '(for [^:]{10,90}\sIELTS\s[^:]{0,60}:)\s+(a minimum overall score of ([0-9.]+)\s+no individual score below ([0-9.]+))');
    if m is not null then v_p := x.provider_id; v_ver := x.active_version; v_doc := x.doc; exit; end if;
  end loop;
  if v_p is null then raise exception 's2332 setup: no such policy copy today'; end if;
  update pipeline.evidence_artifacts a set captured_at = d.captured_at - interval '1 day' from pipeline.evidence_artifacts d where d.id = v_doc and lower(a.source_url) = lower(d.source_url) and a.id <> d.id and a.captured_at >= d.captured_at;  -- a newer unread copy is a case of its own below
  -- the versions the pages were read with hold the same block as the active one: they hold the same test block too
  v_vers := array(select v.version from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_p and security.mapping_module_digest_v1(v_p, v.version, 'english') = security.mapping_module_digest_v1(v_p, v_ver, 'english'));
  v_ids := array(select c.id from (select k.id from catalogue.courses k where k.provider_id = v_p and k.lifecycle_status = 'active' and not exists (select 1 from catalogue.course_english_requirements q where q.course_id = k.id and q.status = 'active')
                                      and exists (select 1 from pipeline.coverage_course_pages g join pipeline.reader_job_item_results z on z.evidence_id = g.evidence_id and z.route = 'fields_v1' and z.status = 'ok' and coalesce(z.output->'ielts', 'null'::jsonb) = 'null'::jsonb and z.recorded_at > now() - interval '6 days' where g.course_id = k.id and g.status = 'bound') and (select count(*) from catalogue.courses o where o.provider_id = v_p and o.canonical_title = k.canonical_title and o.lifecycle_status = 'active') = 1
                                    order by k.id limit 40) c
                  where (select p.reason from security.admit_now_english_proofs_v1(array[c.id]) p limit 1) = 'NO_ENGLISH_ON_PAGE' limit 4);
  if cardinality(v_ids) < 4 then raise exception 's2332 setup: % courses without a score', cardinality(v_ids); end if;
  v_c := v_ids[1];
  select k.id into v_np from catalogue.courses k where k.provider_id = v_p and k.lifecycle_status = 'active' and not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = k.id and g.status = 'bound') and not exists (select 1 from catalogue.course_english_requirements q where q.course_id = k.id and q.status = 'active')
     and (select p.reason from security.admit_now_english_proofs_v1(array[k.id]) p limit 1) = 'NO_BOUND_PAGE' and (select count(*) from catalogue.courses o where o.provider_id = v_p and o.canonical_title = k.canonical_title and o.lifecycle_status = 'active') = 1 order by k.id limit 1;
  delete from catalogue.course_english_requirements q where q.course_id = any (v_ids || v_np);  -- inactive rows of earlier scores: the cases below start from none
  b0 := jsonb_build_object('contract', 'english_policy_v1', 'provider_id', v_p, 'evidence', jsonb_build_array(jsonb_build_object('id', v_doc, 'sha256', (select content_hash from pipeline.evidence_artifacts where id = v_doc), 'year', v_year, 'year_quote', v_year::text, 'audience_quote', null, 'years_aside', '[]'::jsonb, 'other_audience_quotes', '[]'::jsonb)),
    'rules', jsonb_build_array(jsonb_build_object('rule_id', 'T1', 'precedence', 1, 'level', 'A', 'match', jsonb_build_object('exact_titles', (select jsonb_agg(c.canonical_title) from catalogue.courses c where c.id = any (v_ids || v_np))))),
    'levels', jsonb_build_object('A', jsonb_build_object('IELTS', jsonb_build_object('overall', m[3]::numeric, 'min_each', m[4]::numeric, 'quote', jsonb_build_array(m[1], m[2])),
                                                          'PTE', jsonb_build_object('overall', 50, 'min_each', 50), 'CAE', jsonb_build_object('overall', 170, 'bands', jsonb_build_object('speaking', 170, 'writing', 170), 'quote', m[2]))));
  update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{english}', b0) where v.provider_id = v_p and v.version = any (v_vers);

  -- (A) no signed answer, no proof; then the answers, asked for by the service's own list
  r := security.admit_now_english_from_policy_v1(v_ids, 'rolled-back test s2332');
  if r->'counts' is distinct from jsonb_build_object('NO_SIGNED_READING', cardinality(v_ids)) then raise exception '(A) before any answer: %', r->'counts'; end if;
  v_ans := public.svc_untether_op_requests_v2('english_policy', v_p, 100, array[v_p, v_c]);
  if (v_ans->>'due')::integer <> 2 or v_ans #>> '{requests,0,field}' <> 'english' then raise exception '(A) the list for one course: due %, %', v_ans->>'due', left((v_ans #> '{requests,0,input}')::text, 300); end if;
  if security.s2332_answers(v_p, '{"omit":true}'::jsonb) ->> 'SPAN_MISSING' <> '1' then raise exception '(A) an answer without one part was stored'; end if;
  v_ans := security.s2332_answers(v_p);
  v_say := v_say || format('answers: %s', v_ans);

  -- (A) preview, (B) write
  select max(id) into v_ev from pipeline.admin_control_events;
  r := security.admit_now_english_from_policy_v1(v_ids, 'rolled-back test s2332');
  v_say := v_say || format('preview of %s courses: %s', cardinality(v_ids), r->'counts');
  if r->>'preview' <> 'true' or (select count(*) from jsonb_array_elements(r->'rows') z where z.value->>'test' = 'IELTS' and z.value->>'outcome' = 'ROW_VERIFIED') <> cardinality(v_ids) then raise exception '(B) preview: %', left(r::text, 1800); end if;
  if (select count(*) from jsonb_array_elements(r->'rows') z where z.value->>'test' = 'PTE' and z.value->>'outcome' = 'QUOTE_NOT_GIVEN') <> cardinality(v_ids) or (select count(*) from jsonb_array_elements(r->'rows') z where z.value->>'test' = 'CAE' and z.value->>'outcome' = 'FOUR_PARTS_NOT_GIVEN') <> cardinality(v_ids) then
    raise exception '(D) another test without a quote or without its parts: %', left(r::text, 1800); end if;
  if exists (select 1 from catalogue.course_english_requirements q where q.course_id = any (v_ids)) or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.area = 'english' and (e.detail->>'course_id')::uuid = any (v_ids)) then raise exception '(A) the preview wrote'; end if;
  -- one held sibling in the same call
  insert into pipeline.manual_locks (entity, entity_id, field, mode) select 'course', v_ids[4], 'english', (select l.mode from pipeline.manual_locks l where l.entity = 'course' limit 1);
  r := security.admit_now_english_from_policy_v1(v_ids[2:4], 'rolled-back test s2332', false);
  if (r->>'admitted')::integer <> 2 or r->>'route' <> 'security.admit_now_english_from_policy_v1' or not r->'counts' ? 'MANUAL_LOCK' then raise exception '(B) write: %', left(r::text, 1800); end if;
  v_say := v_say || format('written: %s, feeds %s', r->'counts', (select jsonb_agg(z.value->'feeds') from jsonb_array_elements(r->'rows') z where z.value->>'outcome' = 'ADMITTED'));
  if (select count(*) from catalogue.course_english_requirements q where q.course_id = any (v_ids[2:3]) and q.status = 'active' and q.english_test_id = v_ielts and q.overall_score = m[3]::numeric and q.evidence_id = v_doc and q.source_requirement_key = 'policy:' || v_doc
         and (select count(*) from jsonb_each_text(q.component_scores) k where k.value::numeric = m[4]::numeric) = 4) <> 2 or (select count(*) from catalogue.course_english_requirements q where q.course_id = any (v_ids) and q.status = 'active') <> 2 then
    raise exception '(B) the rows: %', (select jsonb_agg(to_jsonb(q)) from catalogue.course_english_requirements q where q.course_id = any (v_ids)); end if;
  if (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.area = 'english' and e.action = 'admit_now_english' and (e.detail->>'course_id')::uuid = any (v_ids[2:3]) and e.detail->>'from' = 'english_policy' and e.detail #>> '{policy,rule}' = 'T1' and e.detail->>'write' = 'insert'
         and e.detail #>> '{evidence,id}' = v_doc::text and e.detail->>'quote' <> '' and e.detail->>'reader_job_id' is not null) <> 2 then raise exception '(B) the receipts'; end if;
  select stable_key into v_key from catalogue.courses where id = v_ids[2];
  foreach v_w in array array[public.website_v3_course(v_key), public.zoho_v3_course(v_key), public.website_v2_course(v_key)] loop
    if not exists (select 1 from jsonb_array_elements(v_w #> '{item,english_requirements}') e where e.value->>'test_code' = 'IELTS' and (e.value->>'min_overall_score')::numeric = m[3]::numeric and (e.value->>'min_band_score')::numeric = m[4]::numeric and coalesce(e.value->>'source', 'university_policy') = 'university_policy') then
      raise exception '(B) a feed: %', left(v_w::text, 600); end if;
  end loop;
  r := security.admit_now_english_from_policy_v1(array[v_ids[2]], 'rolled-back test s2332', false);
  if r #>> '{rows,0,outcome}' <> 'ENGLISH_ALREADY_LIVE' then raise exception '(B) a second call: %', left(r::text, 900); end if;

  -- (C)
  select id into v_row from catalogue.course_english_requirements where course_id = v_ids[3] and status = 'active';
  v_rec := security.course_english_row_withdraw_v1(array[v_row], 'rolled-back test s2332', 'S1-Build-3', v_doc, null);
  if (v_rec->>'withdrawn')::integer <> 1 then raise exception '(C) take back: %', v_rec; end if;
  r := security.admit_now_english_from_policy_v1(array[v_ids[3]], 'rolled-back test s2332', false);
  if not exists (select 1 from jsonb_array_elements(r->'rows') z where z.value->>'test' = 'IELTS' and z.value->>'outcome' = 'SCORE_WITHDRAWN_BEFORE') or (r->>'admitted')::integer <> 0 then raise exception '(C) written again: %', left(r::text, 900); end if;

  raise exception 'CF-DBTEST-PASSED s2332: % (% s)', array_to_string(v_say, ' | '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
