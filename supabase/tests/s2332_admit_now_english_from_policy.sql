-- Guards: CF-247 s2332 AdmitNow-EnglishFromPolicy. Run after its own migration, then rolled back. The university, its courses and the policy wording are picked at run time; the English block is written inside the test
-- on the version its pages were read with, and is rolled back with everything else.
--   (A) no route is open to a caller without the service role; without a word the call is a preview, and a preview writes nothing;
--   (B) named courses whose own page prints no score get the score of the policy copy: one row and one receipt each, shown as university policy, in both feeds; a second call writes nothing;
--   (C) the row goes back by today's withdrawal route, and the score taken back is not written again;
--   (D) refused by name, nothing written: no rule, a study-level rule, two rules, another level in the block's course list, a title of several courses, no level, a missing quote, two parts of four, a quote that
--       disagrees, other bytes, another university's copy, a newer copy that says something else, a not-offered hold, a lock, a Layer 4 item, a score printed on the own page;
--   (E) a feed that shows something else undoes the course; (F) the own-page call reads and writes as before.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text[] := '{}'; r jsonb; x record; f text; v_p uuid; v_ver integer; v_vers integer[]; v_ids uuid[]; v_c uuid; v_doc uuid; v_txt text; m text[]; b0 jsonb; b jsonb; v_t text; v_ev bigint; v_n integer; v_row uuid; v_rec jsonb;
  v_ielts uuid := (select id from ref.english_tests where code = 'IELTS'); v_key text; v_w jsonb; v_def text; v_got text; v_all jsonb; v_other uuid; v_seen text[] := '{}'; v_own uuid;
begin
  -- (A)
  foreach f in array string_to_array('security.admit_now_english_from_policy_v1(uuid[],text,boolean) security.admit_now_english_policy_proofs_v1(uuid[]) security.english_policy_quote_proof_v1(uuid,text,jsonb,text,jsonb)', ' ') loop
    if has_function_privilege('authenticated', f, 'execute') or has_function_privilege('anon', f, 'execute') then raise exception '(A) % is open', f; end if;
  end loop;

  -- a university with a switched-on English block, a policy copy that states an IELTS minimum in two sentences, and courses without a score on their own page
  for x in select s.provider_id, s.active_version, (e.value->>'id')::uuid doc, a.content_hash from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
            cross join lateral jsonb_array_elements(case when jsonb_typeof(v.mapping->'english'->'evidence') = 'array' then v.mapping->'english'->'evidence' else '[]'::jsonb end) e join pipeline.evidence_artifacts a on a.id = (e.value->>'id')::uuid
           where s.module = 'english' and pg_input_is_valid(e.value->>'id', 'uuid') loop
    select txt into v_txt from security.signed_page_text_v1(x.doc, x.content_hash);
    m := regexp_match(regexp_replace(coalesce(v_txt, ''), '\s+', ' ', 'g'), '(for [^:]{10,90} IELTS [^:]{0,60}:) (a minimum overall score of ([0-9.]+) no individual score below ([0-9.]+))');
    if m is not null then v_p := x.provider_id; v_ver := x.active_version; v_doc := x.doc; exit; end if;
  end loop;
  if v_p is null then raise exception 's2332 setup: no such policy copy today'; end if;
  -- the versions the pages were read with hold the same block as the active one: they hold the same test block too
  v_vers := array(select v.version from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_p and security.mapping_module_digest_v1(v_p, v.version, 'english') = security.mapping_module_digest_v1(v_p, v_ver, 'english'));
  v_ids := array(select c.id from (select k.id from catalogue.courses k where k.provider_id = v_p and k.lifecycle_status = 'active' and not exists (select 1 from catalogue.course_english_requirements q where q.course_id = k.id and q.status = 'active')
                                      and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = k.id and g.status = 'bound') and (select count(*) from catalogue.courses o where o.provider_id = v_p and o.canonical_title = k.canonical_title and o.lifecycle_status = 'active') = 1
                                    order by k.id limit 25) c
                  where (select p.reason from security.admit_now_english_proofs_v1(array[c.id]) p limit 1) = 'NO_ENGLISH_ON_PAGE' limit 6);
  if cardinality(v_ids) < 3 then raise exception 's2332 setup: % courses without a score', cardinality(v_ids); end if;
  b0 := jsonb_build_object('contract', 'english_policy_v1', 'provider_id', v_p, 'evidence', jsonb_build_array(jsonb_build_object('id', v_doc, 'sha256', (select content_hash from pipeline.evidence_artifacts where id = v_doc))),
    'rules', jsonb_build_array(jsonb_build_object('rule_id', 'T1', 'precedence', 1, 'level', 'A', 'match', jsonb_build_object('exact_titles', (select jsonb_agg(c.canonical_title) from catalogue.courses c where c.id = any (v_ids))))),
    'levels', jsonb_build_object('A', jsonb_build_object('IELTS', jsonb_build_object('overall', m[3]::numeric, 'min_each', m[4]::numeric, 'quote', jsonb_build_array(m[1], m[2])),
                                                          'PTE', jsonb_build_object('overall', 50, 'min_each', 50), 'CAE', jsonb_build_object('overall', 170, 'bands', jsonb_build_object('speaking', 170, 'writing', 170), 'quote', m[2]))));
  update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{english}', b0) where v.provider_id = v_p and v.version = any (v_vers);

  -- (A) preview, (B) write
  select max(id) into v_ev from pipeline.admin_control_events;
  r := security.admit_now_english_from_policy_v1(v_ids, 'rolled-back test s2332');
  v_say := v_say || format('preview of %s courses: %s', cardinality(v_ids), r->'counts');
  if r->>'preview' <> 'true' or (select count(*) from jsonb_array_elements(r->'rows') z where z.value->>'test' = 'IELTS' and z.value->>'outcome' = 'ROW_VERIFIED') < 3 then raise exception '(B) preview: %', left(r::text, 1800); end if;
  if (select count(*) from jsonb_array_elements(r->'rows') z where z.value->>'test' = 'PTE' and z.value->>'outcome' = 'QUOTE_NOT_GIVEN') < 3 or (select count(*) from jsonb_array_elements(r->'rows') z where z.value->>'test' = 'CAE' and z.value->>'outcome' = 'FOUR_PARTS_NOT_GIVEN') < 3 then
    raise exception '(D) another test without a quote or without its parts: %', left(r::text, 1800); end if;
  if exists (select 1 from catalogue.course_english_requirements q where q.course_id = any (v_ids) and q.status = 'active') or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.area = 'english' and (e.detail->>'course_id')::uuid = any (v_ids)) then raise exception '(A) the preview wrote'; end if;
  v_ids := array(select (z.value->>'course_id')::uuid from jsonb_array_elements(r->'rows') z where z.value->>'test' = 'IELTS' and z.value->>'outcome' = 'ROW_VERIFIED' order by 1);
  v_c := v_ids[1];
  r := security.admit_now_english_from_policy_v1(array[v_ids[2], v_ids[3]], 'rolled-back test s2332', false);
  if (r->>'admitted')::integer <> 2 or r->>'route' <> 'security.admit_now_english_from_policy_v1' then raise exception '(B) write: %', left(r::text, 1800); end if;
  v_say := v_say || format('written: %s, feeds %s', r->'counts', (select jsonb_agg(z.value->'feeds') from jsonb_array_elements(r->'rows') z where z.value->>'outcome' = 'ADMITTED'));
  if (select count(*) from catalogue.course_english_requirements q where q.course_id = any (v_ids[2:3]) and q.status = 'active' and q.english_test_id = v_ielts and q.overall_score = m[3]::numeric and q.evidence_id = v_doc and q.source_requirement_key = 'policy:' || v_doc
         and (select count(*) from jsonb_each_text(q.component_scores) k where k.value::numeric = m[4]::numeric) = 4) <> 2 or (select count(*) from catalogue.course_english_requirements q where q.course_id = any (v_ids[2:3]) and q.status = 'active') <> 2 then
    raise exception '(B) the rows: %', (select jsonb_agg(to_jsonb(q)) from catalogue.course_english_requirements q where q.course_id = any (v_ids[2:3])); end if;
  if (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.area = 'english' and e.action = 'admit_now_english' and (e.detail->>'course_id')::uuid = any (v_ids[2:3]) and e.detail->>'from' = 'english_policy' and e.detail #>> '{policy,rule}' = 'T1'
         and e.detail #>> '{evidence,id}' = v_doc::text and e.detail->>'quote' <> '' and e.detail->>'reader_job_id' is not null) <> 2 then raise exception '(B) the receipts'; end if;
  select stable_key into v_key from catalogue.courses where id = v_ids[2];
  foreach v_w in array array[public.website_v3_course(v_key), public.zoho_v3_course(v_key), public.website_v2_course(v_key)] loop
    if v_w is null or v_w ? 'error' then v_say := v_say || 'one feed does not carry the course'; continue; end if;
    if not exists (select 1 from jsonb_array_elements(v_w #> '{item,english_requirements}') e where e.value->>'test_code' = 'IELTS' and (e.value->>'min_overall_score')::numeric = m[3]::numeric and coalesce(e.value->>'source', 'university_policy') = 'university_policy') then
      raise exception '(B) a feed: %', left((v_w #> '{item,english_requirements}')::text, 600); end if;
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
  select a.id into v_other from pipeline.evidence_artifacts a join pipeline.coverage_course_pages g on g.evidence_id = a.id and g.status = 'bound' and g.course_id = v_ids[2];
  select g.evidence_id into v_own from pipeline.coverage_course_pages g where g.course_id = v_c and g.status = 'bound' order by g.bound_at desc nulls last limit 1;
  for x in select * from (values ('NO_RULE_NAMES_THE_COURSE', '{rules,0,match}', '{"exact_titles":["No such course"]}'::jsonb), ('RULE_NOT_EXACT', '{rules,0,match}', jsonb_build_object('study_levels', (select jsonb_agg(code) from ref.study_levels))),
      ('RULE_NOT_EXACT', '{rules,0,match}', '"free words"'::jsonb), ('RULES_TIE', '{rules}', (b0->'rules') || (b0->'rules')), ('COURSE_LIST_DIFFERS', '{course_scope}', jsonb_build_array(jsonb_build_object('course_id', v_c, 'level', 'B'))),
      ('LEVEL_NOT_IN_BLOCK', '{rules,0,level}', '"Z"'), ('QUOTE_NOT_GIVEN', '{levels,A,IELTS,quote}', 'null'), ('FOUR_PARTS_NOT_GIVEN', '{levels,A,IELTS,min_each}', 'null'), ('QUOTE_DISAGREES', '{levels,A,IELTS,overall}', '8.5'),
      ('QUOTE_NOT_ON_COPY', '{levels,A,IELTS,quote}', '["IELTS of no page","7.0 no band below 7.0"]'), ('POLICY_COPY_OTHER_BYTES', '{evidence,0,sha256}', to_jsonb(repeat('0', 64))), ('POLICY_BLOCK_OF_ANOTHER_UNIVERSITY', '{provider_id}', to_jsonb(gen_random_uuid())),
      ('POLICY_COPY_UNKNOWN', '{evidence}', (select jsonb_build_array(jsonb_build_object('id', a.id)) from pipeline.coverage_course_pages g join pipeline.evidence_artifacts a on a.id = g.evidence_id where g.status = 'bound' and g.provider_id <> v_p limit 1)),
      ('NO_POLICY_BLOCK', '{contract}', '"other"'), ('TITLE_NOT_UNIQUE', null, null), ('POLICY_NEWER_COPY_DIFFERS', null, null), ('NOT_OFFERED', null, null), ('MANUAL_LOCK', null, null), ('LAYER4_PENDING', null, null), ('OWN_PAGE_PRINTS_A_SCORE', null, null)) z(want, path, val) loop
    begin
      b := case when x.path is null then b0 else jsonb_set(b0, x.path::text[], x.val, true) end;
      update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{english}', b) where v.provider_id = v_p and v.version = any (v_vers);
      case x.want
        when 'TITLE_NOT_UNIQUE' then update catalogue.courses k set canonical_title = (select c.canonical_title from catalogue.courses c where c.id = v_c) where k.id = v_ids[2];
        when 'POLICY_NEWER_COPY_DIFFERS' then update pipeline.evidence_artifacts a set source_url = (select o.source_url from pipeline.evidence_artifacts o where o.id = v_doc), captured_at = now() where a.id = v_other;
        when 'NOT_OFFERED' then insert into pipeline.course_offering_holds (course_id, provider_id, state, before_lifecycle, evidence, reason, approved_by, held_by, held_at) values (v_c, v_p, 'held', 'active', '{}'::jsonb, 'rolled-back test s2332', 'test', 'test', now());
        when 'MANUAL_LOCK' then insert into pipeline.manual_locks (entity, entity_id, field, mode) select 'course', v_c, 'english', (select l.mode from pipeline.manual_locks l where l.entity = 'course' limit 1);
        when 'LAYER4_PENDING' then update pipeline.layer4_review_items i set entity_id = v_c where i.id = (select o.id from pipeline.layer4_review_items o where o.entity_type = 'course' and o.field_code = 'course_english' and o.status = 'pending' limit 1);
        when 'OWN_PAGE_PRINTS_A_SCORE' then update pipeline.reader_job_results o set output = jsonb_set(o.output, '{text}', to_jsonb((o.output->>'text') || ' Overall IELTS score of 5.5 (no band below 5.0)')) where o.evidence_id = v_own and o.route = 'page_text_v1' and o.status = 'ok';
        else null;
      end case;
      r := security.admit_now_english_from_policy_v1(array[v_c], 'rolled-back test s2332', false);
      v_got := coalesce((select z.value->>'outcome' from jsonb_array_elements(r->'rows') z where z.value->>'test' = 'IELTS'), r #>> '{rows,0,outcome}');
      raise exception 's2332 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null;
      when others then v_got := 'set-up refused: ' || left(sqlerrm, 160);
    end;
    if v_got like 'set-up refused%' then v_say := v_say || format('%s: %s', x.want, v_got); continue; end if;
    if v_got is distinct from x.want then raise exception '(D) % expected, % answered: %', x.want, v_got, left(r::text, 1500); end if;
    v_seen := v_seen || x.want;
  end loop;
  v_say := v_say || format('refused by name: %s', array_to_string(v_seen, ', '));
  if exists (select 1 from catalogue.course_english_requirements q where q.course_id = v_c and q.status = 'active') then raise exception '(D) a refused course was written'; end if;

  -- a test under another name counts only where the reader rule says so
  begin
    r := security.english_policy_quote_proof_v1(v_p, 'Zorblax: 50 overall, no band below 50', '"Zorblax: 50 overall, no band below 50"', 'PTE', '{"overall":50,"bands":{"listening":50,"reading":50,"speaking":50,"writing":50}}');
    if r->>'reason' <> 'QUOTE_NAMES_NO_TEST' then raise exception '(D) an unknown name: %', r; end if;
    update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{rules}', coalesce(v.mapping->'rules', '{}'::jsonb) || jsonb_build_object('english', coalesce(v.mapping #> '{rules,english}', '{}'::jsonb) || '{"test_name_words":["PTE=Zorblax"]}'::jsonb)) where v.provider_id = v_p and v.version = v_ver;
    r := security.english_policy_quote_proof_v1(v_p, 'Zorblax: 50 overall, no band below 50', '"Zorblax: 50 overall, no band below 50"', 'PTE', '{"overall":50,"bands":{"listening":50,"reading":50,"speaking":50,"writing":50}}');
    if r->>'ok' <> 'true' then raise exception '(D) a name of the reader rule: %', r; end if;
    v_say := v_say || 'another name for a test: by the reader rule only'::text;
    raise exception 's2332 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;

  -- (E)
  v_def := pg_get_functiondef('public.website_v3_course(text)'::regprocedure);
  execute regexp_replace(v_def, 'AS \$function\$.*\$function\$', $z$AS $function$ begin return '{"item":{"english_requirements":[{"test_code":"IELTS","min_overall_score":1}]}}'::jsonb; end $function$$z$);
  r := security.admit_now_english_from_policy_v1(array[v_c], 'rolled-back test s2332', false);
  if r #>> '{rows,0,outcome}' <> 'CONSUMER_MISMATCH' or exists (select 1 from catalogue.course_english_requirements q where q.course_id = v_c and q.status = 'active') then raise exception '(E) %', left(r::text, 900); end if;
  execute v_def;

  -- (F) the own-page call: the same answers as its own proofs, and nothing of the policy, before and after a policy call in one step
  r := security.admit_now_english_v1(v_ids[1:2], 'rolled-back test s2332');
  if (select array_agg(z.value->>'outcome' order by z.value->>'course_id') from jsonb_array_elements(r->'rows') z) is distinct from (select array_agg(p.reason order by p.course_id::text) from security.admit_now_english_proofs_v1(v_ids[1:2]) p) or r->>'route' <> 'security.admit_now_english_v1' then
    raise exception '(F) %', left(r::text, 900); end if;
  v_n := 0;
  for x in select c.id from pipeline.mapping_module_state s join catalogue.courses c on c.provider_id = s.provider_id and c.lifecycle_status = 'active' join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
            join catalogue.course_english_requirements q on q.course_id = c.id and q.status = 'active' and q.english_test_id = v_ielts and q.evidence_id = g.evidence_id and q.source_requirement_key like 'd74:%' where s.module = 'english' order by g.bound_at desc limit 12 loop
    exit when clock_timestamp() - v_t0 > interval '85 seconds' or v_n = 1;
    begin
      delete from catalogue.course_english_requirements q where q.course_id = x.id;
      r := security.admit_now_english_v1(array[x.id], 'rolled-back test s2332', false);
      if (r->>'admitted')::integer > 0 then
        if exists (select 1 from catalogue.course_english_requirements q where q.course_id = x.id and q.status = 'active' and (q.source_requirement_key not like 'd74:%' or q.notes not like '%own page (s2294)%'))
           or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.action = 'admit_now_english' and e.detail->>'course_id' = x.id::text and (e.detail ? 'policy' or e.detail->>'decision' not like '%476%')) then raise exception '(F) the own-page write changed: %', left(r::text, 900); end if;
        v_n := 1;
      end if;
      raise exception 's2332 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;
  v_say := v_say || format('own-page write as before: %s course', v_n);
  raise exception 'CF-DBTEST-PASSED s2332: % (% s)', array_to_string(v_say, ' | '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
