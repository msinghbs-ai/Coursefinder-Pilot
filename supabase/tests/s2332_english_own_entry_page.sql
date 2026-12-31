-- Guards: CF-247 s2332 AdmitNow-EnglishFromPolicy, the hold S1-Acceptance asked for on 31 December 16:16: an entry page of the course's own that prints a score, points to a rule or was never read keeps the policy off,
-- also when the page does not prove that it is for international students. Run after its own migration, then rolled back. The university, its courses and its pages are picked at run time; the English block is written
-- inside the test on the versions its pages were read with, and the container's answers are made in the test in the operation's own form (the operation itself is proved in the contract spec).
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_t0 timestamptz := clock_timestamp(); x record; r jsonb; v_p uuid; v_ver integer; v_vers integer[]; v_c uuid; v_page uuid; v_view text; v_n integer; v_got text; v_seen text[] := '{}'; v_b jsonb; v_req record; v_say jsonb; v_id uuid; v_year integer := security.d74_reporting_year_v1();
begin
  -- a course without a live score whose bound page prints none, with an entry page of its own that prints one and does not prove the international view
  for x in select c.id, c.provider_id pid, k.ev, a.source_url from (select distinct u.provider_id from pipeline.reader_rules u where u.field = 'aer' and u.rule_key = 'companion_pages') p join catalogue.courses c on c.provider_id = p.provider_id and c.lifecycle_status = 'active'
            cross join lateral security.entry_companion_copies_v1(c.provider_id, c.id) k(ev) join pipeline.evidence_artifacts a on a.id = k.ev
           where not exists (select 1 from catalogue.course_english_requirements q where q.course_id = c.id and q.status = 'active')
             and (select count(*) from catalogue.courses o where o.provider_id = c.provider_id and o.canonical_title = c.canonical_title and o.lifecycle_status = 'active') = 1
             and (select z.output->>'international_view' = 'false' and z.output #>> '{ielts,overall}' is not null from pipeline.reader_job_item_results z where z.evidence_id = k.ev and z.route = 'fields_v1' and z.status = 'ok' order by z.recorded_at desc limit 1)
           order by c.id limit 30 loop
    if (select p.reason from security.admit_now_english_proofs_v1(array[x.id]) p limit 1) = 'NO_ENGLISH_ON_PAGE' then v_p := x.pid; v_c := x.id; v_page := x.ev; exit; end if;
  end loop;
  if v_c is null then raise exception 's2332 setup: no such course today'; end if;
  select active_version into v_ver from pipeline.mapping_module_state where provider_id = v_p and module = 'english';
  v_vers := array(select v.version from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_p and security.mapping_module_digest_v1(v_p, v.version, 'english') = security.mapping_module_digest_v1(v_p, v_ver, 'english'));
  -- the block names the course by its exact title; its copy is the bound page, which carries no such quote: a course the entry page lets through is refused by the policy step, never written
  select g.evidence_id into v_id from pipeline.coverage_course_pages g where g.course_id = v_c and g.status = 'bound' order by g.bound_at desc nulls last limit 1;
  v_b := jsonb_build_object('contract', 'english_policy_v1', 'provider_id', v_p, 'evidence', jsonb_build_array(jsonb_build_object('id', v_id, 'year', v_year, 'year_quote', null, 'audience_quote', null, 'years_aside', '[]'::jsonb, 'other_audience_quotes', '[]'::jsonb)),
    'rules', jsonb_build_array(jsonb_build_object('rule_id', 'T1', 'precedence', 1, 'level', 'A', 'match', jsonb_build_object('exact_titles', (select jsonb_build_array(c.canonical_title) from catalogue.courses c where c.id = v_c)))),
    'levels', jsonb_build_object('A', jsonb_build_object('IELTS', jsonb_build_object('overall', 5, 'min_each', 5, 'quote', jsonb_build_array('words of a rule', '5.0 no band below 5.0')))));
  update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{english}', coalesce(v.mapping->'english', '{}'::jsonb) || v_b) where v.provider_id = v_p and v.version = any (v_vers);
  if (select p.reason from security.admit_now_english_proofs_v1(array[v_c]) p limit 1) is distinct from 'NO_ENGLISH_ON_PAGE' then raise exception 's2332 setup: the course does not reach the policy step'; end if;
  -- the readings name the page, and the container is asked for it as for an own page
  select count(*) into v_n from security.english_policy_readings_v1(array[v_c]) y where y.purpose = 'entry_page' and y.evidence_id = v_page and y.why is null and y.ref is not null and y.input->>'ask' = 'own_page';
  if v_n <> 1 then raise exception 'the readings name the entry page % times: %', v_n, (select jsonb_agg(to_jsonb(y) - 'input' - 'keys') from security.english_policy_readings_v1(array[v_c]) y); end if;
  if not exists (select 1 from security.untether_op_cases_v1('english_policy', v_p) y where y.evidence_id = v_page and y.intake_id = v_c) then raise exception 'the entry page is not among the readings to ask for'; end if;

  for x in select * from (values ('OWN_ENTRY_PAGE_NOT_READ', 'no answer yet'), ('OWN_ENTRY_PAGE_PRINTS_A_SCORE', 'a score, no proof of the international view'), ('OWN_ENTRY_PAGE_POINTS_TO_A_RULE', 'words of another rule'),
      ('OWN_ENTRY_PAGE_NOT_READ', 'the page text never read'), ('OWN_ENTRY_PAGE_NOT_READ', 'a newer copy nobody has read'), ('QUOTE_NOT_ON_COPY', 'a clear entry page: the policy step answers')) z(want, note) loop
    v_got := null; r := null;
    begin
      -- the answers of this one course: every page clear, the entry page as the case says
      for v_req in select y.evidence_id, y.ref, y.input, y.purpose from security.english_policy_readings_v1(array[v_c]) y where y.ref is not null and y.why is null loop
        continue when x.note = 'no answer yet' and v_req.evidence_id = v_page;
        v_say := jsonb_build_object('ok', true, 'op', 'english_policy', 'op_version', 1, 'evidence_sha256', v_req.ref->>'copy', 'build', security.reader_build_intended_v1()->>'build', 'request', jsonb_build_object('evidence_id', v_req.evidence_id), 'signature', repeat('a', 64), 'unbacked_values', '[]'::jsonb, 'spans', '[]'::jsonb,
          'result', case when v_req.input->>'ask' = 'score' then '{"ask": "score", "hold": "QUOTE_NOT_ON_COPY", "detail": {}}'::jsonb
                         when v_req.evidence_id = v_page and x.want like 'OWN_ENTRY_PAGE_P%' then jsonb_build_object('ask', 'own_page', 'hold', replace(x.want, 'OWN_ENTRY_PAGE_', 'OWN_PAGE_'), 'detail', '{}'::jsonb)
                         else '{"ask": "own_page", "hold": null, "clear": true}'::jsonb end);
        perform public.svc_untether_op_answer_store_v1('english_policy', v_req.evidence_id, v_req.ref, v_say, 'rolled-back test s2332');
      end loop;
      if x.note = 'the page text never read' then update pipeline.reader_job_items i set fenced = false where i.evidence_id = v_page and i.route = 'page_text_v1';
      elsif x.note = 'a newer copy nobody has read' then
        select a.id into v_id from pipeline.evidence_artifacts a where a.entity_id = v_p and a.storage_path is not null and a.id <> v_page and not exists (select 1 from pipeline.reader_job_results o where o.evidence_id = a.id and o.route = 'page_text_v1')
           and not exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = a.id) and a.evidence_type is distinct from 'provider_course_page_text' order by a.id limit 1;
        if v_id is null then raise exception 'no unread copy to use'; end if;
        update pipeline.evidence_artifacts a set source_url = d.source_url, captured_at = d.captured_at + interval '1 hour' from pipeline.evidence_artifacts d where a.id = v_id and d.id = v_page;
        perform set_config('cf.entry_companions', '', true); perform set_config('cf.english_entry_unread', '', true);  -- the lists of this transaction are read again
      end if;
      r := security.admit_now_english_from_policy_v1(array[v_c], 'rolled-back test s2332', false);
      v_got := coalesce((select z.value->>'outcome' from jsonb_array_elements(r->'rows') z where z.value->>'test' = 'IELTS'), r #>> '{rows,0,outcome}');
      if exists (select 1 from catalogue.course_english_requirements q where q.course_id = v_c and q.status = 'active') then v_got := v_got || ', but a score was written'; end if;
      raise exception 's2332 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null;
      when others then v_got := 'set-up refused: ' || left(sqlerrm, 300);
    end;
    if v_got is distinct from x.want then raise exception '% (%) expected, % answered: %', x.want, x.note, v_got, left(r::text, 1500); end if;
    v_seen := v_seen || (x.want || ' (' || x.note || ')');
  end loop;
  raise exception 'CF-DBTEST-PASSED s2332 entry page: % cases by name: %; the page is asked for once, nothing written (% s)', cardinality(v_seen), array_to_string(v_seen, ', '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
