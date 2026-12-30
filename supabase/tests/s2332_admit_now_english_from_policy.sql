-- Guards: CF-247 s2332 AdmitNow-EnglishFromPolicy (COORD-S1 releases 549 and 556). Run after its own migration, then rolled back. The university, its courses and the policy wording are picked at run time. The English block
-- is written inside the test on the versions its pages were read with; the container's answers are made in the test in the operation's own form and stored through the service's own store (the operation itself is proved in
-- the contract spec and on stored pages).
--   (A) nothing is open to a caller without the service role; without a word a call is a preview, and a preview writes nothing; without a signed answer nothing is proved;
--   (B) named courses whose own page prints no score get the policy's: one row and one receipt each, shown as university policy in both feeds; a second call writes nothing; a held sibling does not stop a valid one;
--   (C) the row goes back by today's withdrawal route, and the score taken back is not written again;
--   (D) refused by name, nothing written: every rule, copy, year, audience, reading, build and page fixture of the hold of 31 December 01:16;
--   (E) a feed that shows something else undoes the course; (F) the own-page call reads and writes as before;
--   (G) replacing: a general score off and the proved one on in one step with two receipts; again: unchanged; back by the receipt; everything else leaves the old rows byte for byte.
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
  for x in select p.oid::regprocedure::text fn from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and p.proname ~ 'english_policy|english_from_policy|signed_page_text_v1' loop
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
                                      and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = k.id and g.status = 'bound') and (select count(*) from catalogue.courses o where o.provider_id = v_p and o.canonical_title = k.canonical_title and o.lifecycle_status = 'active') = 1
                                    order by k.id limit 40) c
                  where (select p.reason from security.admit_now_english_proofs_v1(array[c.id]) p limit 1) = 'NO_ENGLISH_ON_PAGE' limit 5);
  if cardinality(v_ids) < 4 then raise exception 's2332 setup: % courses without a score', cardinality(v_ids); end if;
  v_c := v_ids[1];
  select k.id into v_np from catalogue.courses k where k.provider_id = v_p and k.lifecycle_status = 'active' and not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = k.id and g.status = 'bound') and not exists (select 1 from catalogue.course_english_requirements q where q.course_id = k.id and q.status = 'active')
     and (select p.reason from security.admit_now_english_proofs_v1(array[k.id]) p limit 1) = 'NO_BOUND_PAGE' and (select count(*) from catalogue.courses o where o.provider_id = v_p and o.canonical_title = k.canonical_title and o.lifecycle_status = 'active') = 1 order by k.id limit 1;
  delete from catalogue.course_english_requirements q where q.course_id = any (v_ids || v_np);  -- inactive rows of earlier scores: the cases below start from none
  b0 := jsonb_build_object('contract', 'english_policy_v1', 'provider_id', v_p, 'evidence', jsonb_build_array(jsonb_build_object('id', v_doc, 'sha256', (select content_hash from pipeline.evidence_artifacts where id = v_doc), 'year', v_year, 'year_quote', v_year::text, 'audience_quote', null)),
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
    if not exists (select 1 from jsonb_array_elements(v_w #> '{item,english_requirements}') e where e.value->>'test_code' = 'IELTS' and (e.value->>'min_overall_score')::numeric = m[3]::numeric and (e.value->>'min_band_score')::numeric = m[4]::numeric and coalesce(e.value->>'source', '') = 'university_policy') then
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

  -- (D) each case by itself, undone after it
  select g.evidence_id into v_own from pipeline.coverage_course_pages g where g.course_id = v_c and g.status = 'bound' order by g.bound_at desc nulls last limit 1;
  select g.evidence_id into v_other from pipeline.coverage_course_pages g where g.course_id = v_ids[2] and g.status = 'bound' order by g.bound_at desc nulls last limit 1;
  for x in select * from (values ('NO_RULE_NAMES_THE_COURSE', '{rules,0,match}', '{"exact_titles":["No such course"]}'::jsonb, ''), ('RULE_NOT_EXACT', '{rules,0,match}', jsonb_build_object('study_levels', (select jsonb_agg(code) from ref.study_levels)), 'a study level'),
      ('RULE_NOT_EXACT', '{rules,0,match}', '"free words"'::jsonb, 'free words'), ('RULES_TIE', '{rules}', (b0->'rules') || (b0->'rules'), ''), ('COURSE_LIST_DIFFERS', '{course_scope}', jsonb_build_array(jsonb_build_object('course_id', v_c, 'level', 'B')), ''),
      ('LEVEL_NOT_IN_BLOCK', '{rules,0,level}', '"Z"', ''), ('QUOTE_NOT_GIVEN', '{levels,A,IELTS,quote}', 'null', ''), ('FOUR_PARTS_NOT_GIVEN', '{levels,A,IELTS,min_each}', 'null', 'omitted parts'), ('QUOTE_DISAGREES', '{levels,A,IELTS,overall}', '8.5', ''),
      ('QUOTE_NOT_ON_COPY', '{levels,A,IELTS,quote}', '["IELTS of no page","7.0 no band below 7.0"]', ''), ('POLICY_COPY_OTHER_BYTES', '{evidence,0,sha256}', to_jsonb(repeat('0', 64)), ''), ('POLICY_BLOCK_OF_ANOTHER_UNIVERSITY', '{provider_id}', to_jsonb(gen_random_uuid()), ''),
      ('POLICY_COPY_UNKNOWN', '{evidence}', (select jsonb_build_array(jsonb_build_object('id', a.id)) from pipeline.coverage_course_pages g join pipeline.evidence_artifacts a on a.id = g.evidence_id where g.status = 'bound' and g.provider_id <> v_p limit 1), ''),
      ('POLICY_YEAR_NOT_THIS_YEAR', '{evidence,0,year}', to_jsonb(v_year - 1), 'wrong year'), ('POLICY_YEAR_NOT_STATED', '{evidence}', jsonb_build_array((b0 #> '{evidence,0}') - 'year_quote'), ''), ('POLICY_AUDIENCE_NOT_STATED', '{evidence}', jsonb_build_array((b0 #> '{evidence,0}') - 'audience_quote'), ''),
      ('AUDIENCE_QUOTE_NOT_ON_COPY', '{evidence,0,audience_quote}', '"for another audience"', 'wrong audience'), ('NO_POLICY_BLOCK', '{contract}', '"other"', ''), ('TITLE_NOT_UNIQUE', null, null, ''), ('POLICY_NEWER_COPY_NOT_READ', null, null, 'newer, unread'), ('POLICY_NEWER_COPY_NOT_READ', null, null, 'newer, no answer'),
      ('POLICY_NEWER_COPY_DIFFERS', null, null, 'newer, changed'), ('ROW_VERIFIED', null, null, 'newer, the same'), ('NOT_OFFERED', null, null, ''), ('MANUAL_LOCK', null, null, ''), ('LAYER4_PENDING', null, null, ''), ('OWN_PAGE_PRINTS_A_SCORE', null, null, ''), ('OWN_PAGE_POINTS_TO_A_RULE', null, null, 'an indirect stricter rule'),
      ('POLICY_TEXT_NOT_READ', null, null, 'fenced by another job only'), ('POLICY_TEXT_NOT_READ', null, null, 'a build never confirmed'), ('NO_SIGNED_READING', null, null, 'an answer of an old build')) z(want, path, val, note) loop
    v_got := null; r := null;
    begin
      b := case when x.path is null then b0 else jsonb_set(b0, x.path::text[], x.val, true) end;
      update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{english}', b) where v.provider_id = v_p and v.version = any (v_vers);
      case
        when x.want = 'TITLE_NOT_UNIQUE' then update catalogue.courses k set canonical_title = (select c.canonical_title from catalogue.courses c where c.id = v_c) where k.id = v_ids[2];
        when x.note like 'newer,%' then
          update pipeline.evidence_artifacts a set source_url = d.source_url, captured_at = d.captured_at + interval '1 hour' from pipeline.evidence_artifacts d where a.id = v_other and d.id = v_doc;
          if x.note = 'newer, unread' then update pipeline.reader_job_results o set status = 'failed' where o.evidence_id = v_other and o.route = 'page_text_v1';
          else update pipeline.reader_job_results o set output = jsonb_set(o.output, '{text}', to_jsonb(v_txt || ' newer')) where o.evidence_id = v_other and o.route = 'page_text_v1'; end if;
        when x.want = 'NOT_OFFERED' then insert into pipeline.course_offering_holds (course_id, provider_id, state, before_lifecycle, evidence, reason, approved_by, held_by, held_at) values (v_c, v_p, 'held', 'active', '{}'::jsonb, 'rolled-back test s2332', 'test', 'test', now());
        when x.want = 'MANUAL_LOCK' then insert into pipeline.manual_locks (entity, entity_id, field, mode) select 'course', v_c, 'english', (select l.mode from pipeline.manual_locks l where l.entity = 'course' limit 1);
        when x.want = 'LAYER4_PENDING' then update pipeline.layer4_review_items i set entity_id = v_c where i.id = (select o.id from pipeline.layer4_review_items o where o.entity_type = 'course' and o.field_code = 'course_english' and o.status = 'pending' limit 1);
        when x.want like 'OWN_PAGE%' then delete from pipeline.untether_op_answers o where o.operation = 'english_policy' and o.evidence_id = v_own; perform security.s2332_answers(v_p, jsonb_build_object(v_c::text, x.want));
        when x.note = 'fenced by another job only' then update pipeline.reader_job_items i set fenced = false where i.evidence_id = v_doc and i.route = 'page_text_v1' and i.job_id in (select o.job_id from pipeline.reader_job_results o where o.evidence_id = v_doc and o.route = 'page_text_v1');
        when x.note = 'a build never confirmed' then update pipeline.reader_job_results o set reader_build = 'never' where o.evidence_id = v_doc and o.route = 'page_text_v1';
        when x.note = 'an answer of an old build' then update pipeline.untether_op_answers o set reader_build = 'old' where o.operation = 'english_policy' and o.evidence_id = v_doc;
        else null;
      end case;
      if x.path is not null or x.note in ('newer, changed', 'newer, the same') then perform security.s2332_answers(v_p, case when x.want = 'AUDIENCE_QUOTE_NOT_ON_COPY' then jsonb_build_object('hold', x.want) when x.note = 'newer, changed' then jsonb_build_object('plus', v_other) else '{}'::jsonb end); end if;
      r := security.admit_now_english_from_policy_v1(array[v_c], 'rolled-back test s2332', x.want = 'ROW_VERIFIED');
      v_got := coalesce((select z.value->>'outcome' from jsonb_array_elements(r->'rows') z where z.value->>'test' = 'IELTS'), r #>> '{rows,0,outcome}');
      raise exception 's2332 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null;
      when others then v_got := 'set-up refused: ' || left(sqlerrm, 160);
    end;
    if v_got is distinct from x.want then raise exception '(D) % (%) expected, % answered: %', x.want, x.note, v_got, left(r::text, 1500); end if;
    v_seen := v_seen || (x.want || case when x.note <> '' then ' (' || x.note || ')' else '' end);
  end loop;
  v_say := v_say || format('%s cases by name: %s', cardinality(v_seen), array_to_string(v_seen, ', '));
  r := security.admit_now_english_from_policy_v1(array[v_np], 'rolled-back test s2332', false);
  if v_np is not null and r #>> '{rows,0,outcome}' <> 'NO_BOUND_PAGE' then raise exception '(D) a first fill without a page: %', left(r::text, 900); end if;
  if exists (select 1 from catalogue.course_english_requirements q where q.course_id in (v_c, v_np)) then raise exception '(D) a refused course was written'; end if;

  -- (E)
  v_def := pg_get_functiondef('public.website_v3_course(text)'::regprocedure);
  execute regexp_replace(v_def, 'AS \$function\$.*\$function\$', $z$AS $function$ begin return '{"item":{"english_requirements":[{"test_code":"IELTS","min_overall_score":1}]}}'::jsonb; end $function$$z$);
  r := security.admit_now_english_from_policy_v1(array[v_c], 'rolled-back test s2332', false);
  if r #>> '{rows,0,outcome}' <> 'CONSUMER_MISMATCH' or exists (select 1 from catalogue.course_english_requirements q where q.course_id = v_c and q.status = 'active') then raise exception '(E) %', left(r::text, 900); end if;
  execute v_def;

  -- (G) a general score of the level on a course with a page (v_c) and on one without (v_np)
  v_src := security.coverage_sweep_source(v_p);
  insert into catalogue.course_english_requirements (course_id, english_test_id, overall_score, component_scores, source_id, evidence_id, confidence, source_requirement_key, status, notes)
  select c, v_ielts, m[3]::numeric - 0.5, jsonb_build_object('listening', m[4]::numeric - 0.5, 'reading', m[4]::numeric - 0.5, 'speaking', m[4]::numeric - 0.5, 'writing', m[4]::numeric - 0.5), v_src, v_doc, 0.8, 'policy:test:ielts', 'active', 'Default for the level (policy)' from unnest(array[v_c, v_np]) c where c is not null;
  select id into v_row from catalogue.course_english_requirements where course_id = v_c and status = 'active';
  if v_row is null then raise exception 's2332 setup: the general score did not stand'; end if;
  for x in select * from (values ('WOULD_REPLACE', ''), ('LIVE_FROM_OWN_PAGE', ''), ('LIVE_SET_BY_A_PERSON', ''), ('LIVE_FROM_ANOTHER_SOURCE', ''), ('MANUAL_LOCK', ''), ('OTHER_TESTS_NOT_PROVED', ''), ('NO_SIGNED_READING', ''), ('CONSUMER_MISMATCH', ''), ('NOTHING_LIVE', ''), ('NO_OWN_PAGE_SCORE_GOES_DOWN', '')) z(want, note) loop
    v_got := null;
    if v_np is null and x.want = 'NO_OWN_PAGE_SCORE_GOES_DOWN' then continue; end if;
    begin
      case x.want
        when 'LIVE_FROM_OWN_PAGE' then update catalogue.course_english_requirements q set source_requirement_key = 'd74:test' where q.id = v_row;
        when 'LIVE_SET_BY_A_PERSON' then update catalogue.course_english_requirements q set source_requirement_key = 'l4:test' where q.id = v_row;
        when 'LIVE_FROM_ANOTHER_SOURCE' then update catalogue.course_english_requirements q set source_requirement_key = 'other:test' where q.id = v_row;
        when 'MANUAL_LOCK' then insert into pipeline.manual_locks (entity, entity_id, field, mode) select 'course', v_c, 'english', (select l.mode from pipeline.manual_locks l where l.entity = 'course' limit 1);
        when 'OTHER_TESTS_NOT_PROVED' then insert into catalogue.course_english_requirements (course_id, english_test_id, overall_score, component_scores, source_id, evidence_id, confidence, source_requirement_key, status) values (v_c, v_pte, 40, '{"listening":40,"reading":40,"speaking":40,"writing":40}', v_src, v_doc, 0.8, 'policy:test:pte', 'active');
        when 'NO_SIGNED_READING' then delete from pipeline.untether_op_answers o where o.operation = 'english_policy' and o.evidence_id = v_doc;
        when 'CONSUMER_MISMATCH' then execute regexp_replace(v_def, 'AS \$function\$.*\$function\$', $z$AS $function$ begin return '{"item":{"english_requirements":[{"test_code":"IELTS","min_overall_score":1}]}}'::jsonb; end $function$$z$);
        when 'NOTHING_LIVE' then delete from catalogue.course_english_requirements q where q.id = v_row;
        when 'NO_OWN_PAGE_SCORE_GOES_DOWN' then update catalogue.course_english_requirements q set overall_score = 9 where q.course_id = v_np;
        else null;
      end case;
      select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_english_requirements q where q.course_id in (v_c, v_np); select max(id) into v_ev from pipeline.admin_control_events;
      r := case x.want when 'WOULD_REPLACE' then security.admit_now_english_from_policy_replace_v1(array[v_c], 'rolled-back test s2332') else security.admit_now_english_from_policy_replace_v1(array[case x.want when 'NO_OWN_PAGE_SCORE_GOES_DOWN' then v_np else v_c end], 'rolled-back test s2332', false) end;
      v_got := r #>> '{rows,0,outcome}';
      if (select jsonb_agg(to_jsonb(q) order by q.id) from catalogue.course_english_requirements q where q.course_id in (v_c, v_np)) is distinct from v_was or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.area = 'english' and (e.detail->>'course_id')::uuid in (v_c, v_np)) then v_got := v_got || ', but something was written'; end if;
      raise exception 's2332 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null;
      when others then v_got := 'set-up refused: ' || left(sqlerrm, 160);
    end;
    if v_got is distinct from x.want then raise exception '(G) % expected, % answered: %', x.want, v_got, left(r::text, 1500); end if;
  end loop;
  select max(id) into v_ev from pipeline.admin_control_events; select to_jsonb(q) into v_was from catalogue.course_english_requirements q where q.id = v_row;
  r := security.admit_now_english_from_policy_replace_v1(array_remove(array[v_c, v_np], null), 'rolled-back test s2332', false);
  if (r->>'replaced')::integer <> 1 + (v_np is not null)::integer or r #>> '{rows,0,receipts,0,old_out}' is null or r #>> '{rows,0,receipts,0,new_in}' is null then raise exception '(G) replace: %', left(r::text, 1800); end if;
  if (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.area = 'english' and e.detail->>'course_id' = v_c::text) <> 2 or (select count(*) from catalogue.course_english_requirements q where q.course_id = v_c and q.status = 'active' and q.overall_score = m[3]::numeric and q.evidence_id = v_doc) <> 1 then
    raise exception '(G) two receipts and one row: %', (select jsonb_agg(jsonb_build_object('a', e.action, 'w', e.detail->>'write')) from pipeline.admin_control_events e where e.id > v_ev and e.detail->>'course_id' = v_c::text); end if;
  select stable_key into v_key from catalogue.courses where id = v_c;
  foreach v_w in array array[public.website_v3_course(v_key), public.zoho_v3_course(v_key)] loop
    if (select count(*) from jsonb_array_elements(v_w #> '{item,english_requirements}') e where e.value->>'test_code' = 'IELTS' and (e.value->>'min_overall_score')::numeric = m[3]::numeric and (e.value->>'min_band_score')::numeric = m[4]::numeric) <> 1 then raise exception '(G) a feed: %', left((v_w #> '{item,english_requirements}')::text, 500); end if;
  end loop;
  v_say := v_say || format('replaced: %s (one with a page%s), two receipts each, new score and lowest part in both feeds', r->'counts', case when v_np is not null then ', one without' else '' end);
  v_n := (select (z.value #>> '{receipts,0,new_in}')::integer from jsonb_array_elements(r->'rows') z where z.value->>'course_id' = v_c::text);
  r := security.admit_now_english_from_policy_replace_v1(array[v_c], 'rolled-back test s2332', false);
  if r #>> '{rows,0,outcome}' <> 'UNCHANGED' then raise exception '(G) again: %', left(r::text, 900); end if;
  r := security.admit_now_english_policy_put_back_v1(array[v_n], 'rolled-back test s2332', 'S1-Build-3');
  if (r->>'put_back')::integer <> 1 or (select to_jsonb(q) - 'updated_at' from catalogue.course_english_requirements q where q.id = v_row) is distinct from v_was - 'updated_at' then raise exception '(G) back: % / %', left(r::text, 500), (select to_jsonb(q) from catalogue.course_english_requirements q where q.id = v_row); end if;
  r := security.admit_now_english_from_policy_replace_v1(array[v_c], 'rolled-back test s2332', false);
  if r #>> '{rows,0,outcome}' not in ('PUT_BACK_BEFORE') then raise exception '(G) after it was put back: %', left(r::text, 900); end if;
  v_say := v_say || 'again: unchanged; put back exactly; not written again; nine other cases leave the old rows byte for byte'::text;

  -- (F) the own-page call: the same answers as its own proofs, and its write as before
  r := security.admit_now_english_v1(array[v_ids[3], v_ids[4]], 'rolled-back test s2332');
  if (select array_agg(z.value->>'outcome' order by z.value->>'course_id') from jsonb_array_elements(r->'rows') z) is distinct from (select array_agg(p.reason order by p.course_id::text) from security.admit_now_english_proofs_v1(array[v_ids[3], v_ids[4]]) p) or r->>'route' <> 'security.admit_now_english_v1' then raise exception '(F) %', left(r::text, 900); end if;
  v_n := 0;
  for x in select c.id from pipeline.mapping_module_state s join catalogue.courses c on c.provider_id = s.provider_id and c.lifecycle_status = 'active' join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
            join catalogue.course_english_requirements q on q.course_id = c.id and q.status = 'active' and q.english_test_id = v_ielts and q.evidence_id = g.evidence_id and q.source_requirement_key like 'd74:%' where s.module = 'english' order by g.bound_at desc limit 12 loop
    exit when clock_timestamp() - v_t0 > interval '90 seconds' or v_n = 1;
    begin
      delete from catalogue.course_english_requirements q where q.course_id = x.id;
      r := security.admit_now_english_v1(array[x.id], 'rolled-back test s2332', false);
      if (r->>'admitted')::integer > 0 then
        if exists (select 1 from catalogue.course_english_requirements q where q.course_id = x.id and q.status = 'active' and (q.source_requirement_key not like 'd74:%' or q.notes not like '%own page (s2294)%'))
           or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.action = 'admit_now_english' and e.detail->>'course_id' = x.id::text and (e.detail ? 'policy' or e.detail->>'decision' not like '%476%' or e.detail->>'write' <> 'insert')) then raise exception '(F) the own-page write changed: %', left(r::text, 900); end if;
        v_n := 1;
      end if;
      raise exception 's2332 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;
  v_say := v_say || format('own-page write as before: %s course', v_n);
  raise exception 'CF-DBTEST-PASSED s2332: % (% s)', array_to_string(v_say, ' | '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
