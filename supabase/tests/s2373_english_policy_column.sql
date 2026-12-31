-- Guards: CF-247 s2373 English-PolicyColumnByHeading (COORD-S1 release 662 section 7). Run after its own migration, then rolled back. The university, its courses and the policy wording are picked at run time; the English block is
-- written inside the test on the versions its pages were read with, and the container's answers are made in the test in the operation's own form (the operation itself is proved in the contract spec, on tables).
--   (A) the new list is open to no caller; a column quote is asked of its own operation, with the stored page's file, and proved on the page's bytes;
--   (B) without a signed answer nothing is proved; with one, the course gets the block's score, one row and one receipt, shown in both feeds, and the row goes back by today's route;
--   (C) another number than the block's, a hold of the container, half a column quote and a copy that is not a web page are refused by name;
--   (D) every other quote is asked as before: the same list, the same digests, and never in the new operation.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

create function security.s2373_answers(p_provider uuid, p_overall numeric, p_each numeric, p_passage text, p_hold text default null) returns jsonb language plpgsql set search_path to '' as $m$
declare r record; o text; v_build text := security.reader_build_intended_v1()->>'build'; a jsonb; k text; v_out jsonb := '{}'::jsonb; v_txt text; v_at integer;
begin
  foreach o in array array['english_policy', 'english_policy_table'] loop
    for r in select * from security.untether_op_cases_v1(o, p_provider) x loop
      a := jsonb_build_object('ok', true, 'op', o, 'op_version', 1, 'evidence_sha256', r.ref->>'copy', 'build', v_build, 'request', jsonb_build_object('evidence_id', r.evidence_id), 'signature', repeat('a', 64), 'unbacked_values', '[]'::jsonb);
      if r.input->>'ask' = 'own_page' then a := a || jsonb_build_object('spans', '[]'::jsonb, 'result', jsonb_build_object('ask', 'own_page', 'hold', null, 'clear', true));
      elsif o = 'english_policy' then continue;
      elsif p_hold is not null then a := a || jsonb_build_object('spans', '[]'::jsonb, 'result', jsonb_build_object('ask', 'score', 'hold', p_hold, 'detail', '{}'::jsonb));
      else
        select s.txt into v_txt from pipeline.evidence_artifacts e cross join lateral security.signed_page_text_v1(e.id, e.content_hash) s where e.id = r.evidence_id; v_at := strpos(v_txt, p_passage);
        a := a || jsonb_build_object('spans', (select jsonb_agg(jsonb_build_object('id', z, 'text', case z when 'overall' then p_overall else p_each end::text)) from unnest(array['overall', 'listening', 'reading', 'speaking', 'writing']) z)
                                              || jsonb_build_array(jsonb_build_object('id', 'passage', 'start', v_at - 1, 'end', v_at - 1 + length(p_passage), 'text', p_passage)),
               'result', jsonb_build_object('ask', 'score', 'hold', null, 'test', r.input->>'test', 'overall', p_overall, 'components', jsonb_build_object('listening', p_each, 'reading', p_each, 'speaking', p_each, 'writing', p_each), 'span', 'passage', 'year', r.input->'year', 'audience', true, 'table', '{"id": "t0", "row": 1, "col": 1}'::jsonb));
      end if;
      k := o || ':' || coalesce(public.svc_untether_op_answer_store_v1(o, r.evidence_id, r.ref, a, 'rolled-back test s2373')->>'reason', 'STORED'); v_out := v_out || jsonb_build_object(k, coalesce((v_out->>k)::integer, 0) + 1);
    end loop;
  end loop;
  return v_out;
end $m$;

do $t$
declare x record; v_p uuid; v_ver integer; v_vers integer[]; v_ids uuid[]; v_doc uuid; v_txt text; m text[]; b0 jsonb; v_year integer; r jsonb; qq record; v_say text[] := '{}'; v_sha text; v_got text; v_n integer; v_row uuid; v_keys jsonb;
begin
  if has_function_privilege('authenticated', 'security.untether_english_policy_table_requests_v1(uuid)', 'execute') or has_function_privilege('service_role', 'security.untether_english_policy_table_requests_v1(uuid)', 'execute') then raise exception '(A) the new list is open'; end if;
  -- a university with a switched-on English block, a policy copy that states an IELTS minimum in two sentences, and courses without a score on their own page
  for x in select s.provider_id, s.active_version, d.id doc, d.content_hash from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
            cross join lateral jsonb_array_elements(case when jsonb_typeof(v.mapping->'english'->'evidence') = 'array' then v.mapping->'english'->'evidence' else '[]'::jsonb end) e join pipeline.evidence_artifacts a on a.id = (e.value->>'id')::uuid
            join pipeline.evidence_artifacts d on lower(d.source_url) = lower(a.source_url) and d.storage_path is not null and exists (select 1 from security.signed_page_text_v1(d.id, d.content_hash))
           where s.module = 'english' and pg_input_is_valid(e.value->>'id', 'uuid') order by s.provider_id, d.captured_at desc loop
    select txt into v_txt from security.signed_page_text_v1(x.doc, x.content_hash);
    m := regexp_match(v_txt, '(for [^:]{10,90}\sIELTS\s[^:]{0,60}:)\s+(a minimum overall score of ([0-9.]+)\s+no individual score below ([0-9.]+))');
    if m is not null then v_p := x.provider_id; v_ver := x.active_version; v_doc := x.doc; exit; end if;
  end loop;
  if v_p is null then raise exception 's2373 setup: no such policy copy today'; end if;
  update pipeline.evidence_artifacts a set captured_at = d.captured_at - interval '1 day' from pipeline.evidence_artifacts d where d.id = v_doc and lower(a.source_url) = lower(d.source_url) and a.id <> d.id and a.captured_at >= d.captured_at;  -- a newer unread copy is a case of its own below
  -- the versions the pages were read with hold the same block as the active one: they hold the same test block too
  v_vers := array(select v.version from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_p and security.mapping_module_digest_v1(v_p, v.version, 'english') = security.mapping_module_digest_v1(v_p, v_ver, 'english'));
  v_ids := array(select c.id from (select k.id from catalogue.courses k where k.provider_id = v_p and k.lifecycle_status = 'active' and not exists (select 1 from catalogue.course_english_requirements q where q.course_id = k.id and q.status = 'active')
                                      and exists (select 1 from pipeline.coverage_course_pages g join pipeline.reader_job_item_results z on z.evidence_id = g.evidence_id and z.route = 'fields_v1' and z.status = 'ok' and coalesce(z.output->'ielts', 'null'::jsonb) = 'null'::jsonb and z.recorded_at > now() - interval '6 days' where g.course_id = k.id and g.status = 'bound') and (select count(*) from catalogue.courses o where o.provider_id = v_p and o.canonical_title = k.canonical_title and o.lifecycle_status = 'active') = 1
                                    order by k.id limit 40) c
                  where (select p.reason from security.admit_now_english_proofs_v1(array[c.id]) p limit 1) = 'NO_ENGLISH_ON_PAGE' limit 4);
  if cardinality(v_ids) < 4 then raise exception 's2373 setup: % courses without a score', cardinality(v_ids); end if;
  v_ids := v_ids[1:2]; v_sha := (select content_hash from pipeline.evidence_artifacts where id = v_doc);
  delete from catalogue.course_english_requirements z where z.course_id = any (v_ids);  -- inactive rows of earlier scores: the cases start from none
  update pipeline.evidence_artifacts set mime_type = 'text/html' where id = v_doc;
  -- the year this copy prints is the year the block states; the setting follows it, so the test says the same on either side of New Year
  v_year := security.d74_reporting_year_v1();
  b0 := jsonb_build_object('contract', 'english_policy_v1', 'provider_id', v_p, 'evidence', jsonb_build_array(jsonb_build_object('id', v_doc, 'sha256', v_sha, 'year', v_year, 'year_quote', null, 'audience_quote', null, 'years_aside', '[]'::jsonb, 'other_audience_quotes', '[]'::jsonb)),
    'rules', jsonb_build_array(jsonb_build_object('rule_id', 'T1', 'precedence', 1, 'level', 'A', 'match', jsonb_build_object('exact_titles', (select jsonb_agg(c.canonical_title) from catalogue.courses c where c.id = any (v_ids))))),
    'levels', jsonb_build_object('A', jsonb_build_object('IELTS', jsonb_build_object('overall', m[3]::numeric, 'min_each', m[4]::numeric, 'quote', '{"heading": "A heading", "row": "A row"}'::jsonb))));
  update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{english}', b0) where v.provider_id = v_p and v.version = any (v_vers);

  -- (A)
  select count(*) into v_n from security.untether_op_cases_v1('english_policy_table', v_p); select * into qq from security.untether_op_cases_v1('english_policy_table', v_p) limit 1;
  if v_n <> 1 or qq.evidence_id <> v_doc or qq.ref->>'copy' is distinct from v_sha or qq.ref->>'kind' <> 'english_policy_table' or qq.input->'table' is distinct from '{"heading": "A heading", "row": "A row"}'::jsonb or qq.input ? 'quote' or qq.printed is not null then raise exception '(A) the list: % %', v_n, to_jsonb(qq); end if;
  if exists (select 1 from security.untether_op_cases_v1('english_policy', v_p) z where z.input->>'ask' = 'score') then raise exception '(A) a column is asked of the quote operation too'; end if;
  r := public.svc_untether_op_requests_v1('english_policy_table', v_p, 5);
  if (r->>'due')::int <> 1 or r #>> '{requests,0,copy_file,path}' is distinct from (select storage_path from pipeline.evidence_artifacts where id = v_doc) or r #>> '{requests,0,field}' <> 'english' or (r #>> '{requests,0,op_version}')::int <> 1 then raise exception '(A) the request: %', r; end if;
  v_say := v_say || '(A) one reading, asked with the stored file and its own digest'::text;

  -- (B)
  select string_agg(distinct p.reason, ',') into v_got from security.admit_now_english_policy_proofs_v1(v_ids) p; if v_got <> 'NO_SIGNED_READING' then raise exception '(B) without an answer: %', v_got; end if;
  r := security.s2373_answers(v_p, m[3]::numeric, m[4]::numeric, m[2]);
  if (r->>'english_policy_table:STORED')::int is distinct from 1 then raise exception '(B) stored: %', r; end if;
  select string_agg(distinct p.reason || ' ' || p.overall, ',') into v_got from security.admit_now_english_policy_proofs_v1(v_ids) p; if v_got is distinct from 'ROW_VERIFIED ' || m[3]::numeric then raise exception '(B) proof: % (%)', v_got, (select jsonb_agg(to_jsonb(p)) from security.admit_now_english_policy_proofs_v1(v_ids) p); end if;
  r := security.admit_now_english_from_policy_v1(v_ids, 's2373 rolled-back proof', false);
  select count(*) into v_n from catalogue.course_english_requirements z where z.course_id = any (v_ids) and z.status = 'active' and z.overall_score = m[3]::numeric;
  if v_n <> 2 then raise exception '(B) written: % %', v_n, r; end if;
  v_say := v_say || '(B) the proved column score is written at two courses, by today''s writer'::text;

  -- (C) other numbers, a hold, half a quote, not a web page
  delete from catalogue.course_english_requirements z where z.course_id = any (v_ids); delete from pipeline.untether_op_answers a where a.operation = 'english_policy_table';
  perform security.s2373_answers(v_p, m[3]::numeric + 1, m[4]::numeric, m[2]);
  select string_agg(distinct p.reason, ',') into v_got from security.admit_now_english_policy_proofs_v1(v_ids) p; if v_got is null or v_got = 'ROW_VERIFIED' then raise exception '(C) another number: %', v_got; end if; v_say := v_say || ('(C) another number: ' || v_got);
  delete from pipeline.untether_op_answers a where a.operation = 'english_policy_table'; perform security.s2373_answers(v_p, 1, 1, m[2], 'TABLE_ROW_NOT_UNIQUE');
  select string_agg(distinct p.reason, ',') into v_got from security.admit_now_english_policy_proofs_v1(v_ids) p; if v_got is distinct from 'TABLE_ROW_NOT_UNIQUE' then raise exception '(C) a hold: %', v_got; end if;
  update pipeline.evidence_artifacts set mime_type = 'application/pdf' where id = v_doc;
  select string_agg(distinct p.reason, ',') into v_got from security.admit_now_english_policy_proofs_v1(v_ids) p; if v_got is distinct from 'POLICY_COPY_NOT_A_WEB_PAGE' then raise exception '(C) not a web page: %', v_got; end if;
  update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{english,levels,A,IELTS,quote}', '{"heading": "A heading"}') where v.provider_id = v_p and v.version = any (v_vers);
  select string_agg(distinct p.reason, ',') into v_got from security.admit_now_english_policy_proofs_v1(v_ids) p; if v_got is distinct from 'QUOTE_NOT_GIVEN' then raise exception '(C) half a column quote: %', v_got; end if;
  v_say := v_say || 'a hold, half a quote and another file kind by name'::text;

  -- (D) a quote in pieces: asked of the old operation, with the digests it had before this change (written out here)
  update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{english,levels,A,IELTS,quote}', jsonb_build_array(m[1], m[2])) where v.provider_id = v_p and v.version = any (v_vers);
  if exists (select 1 from security.untether_op_cases_v1('english_policy_table', v_p)) then raise exception '(D) a quote is asked of the column operation'; end if;
  v_n := 0; v_keys := security.untether_english_policy_keys_v1(v_p);
  for qq in select * from security.untether_op_cases_v1('english_policy', v_p) loop
    v_n := v_n + (qq.input->>'ask' = 'score')::int;
    if qq.ref is distinct from jsonb_build_object('kind', 'english_policy', 'copy', encode(sha256(convert_to(qq.printed, 'UTF8')), 'hex'), 'key', encode(sha256(convert_to(concat_ws('|', qq.input->>'ask', qq.input->>'test'), 'UTF8')), 'hex'), 'registration', encode(sha256(convert_to(qq.input::text, 'UTF8')), 'hex'),
         'rules', encode(sha256(convert_to(v_keys::text, 'UTF8')), 'hex')) or qq.input ? 'table' then raise exception '(D) the digests of a quote moved: %', qq.ref; end if;
  end loop;
  if v_n <> 1 then raise exception '(D) % score readings of a quote', v_n; end if;
  v_say := v_say || '(D) a quote is asked as before'::text;
  raise exception 'CF-DBTEST-PASSED s2373: %', array_to_string(v_say, ' | ');
end $t$;
