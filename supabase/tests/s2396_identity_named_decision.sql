-- CF-247 s2396 Identity-NamedDecision, rolled back. Courses are picked at run time: pages bound to one course whose signed copy ends with "no proof", in two countries; and one page that is held.
--   (1) the empty list changes no outcome of a sample; (2) in each country a decision on a printed sentence of its own gives exactly that course, step 4; withdrawn, the refusal is back;
--   (3) refused by name: the same person twice, a sentence that is not printed, a page that is held, a page that proves a course already; nothing is recorded and nobody else may call;
--   (4) a copy without the sentence is not proved by the decision; (5) a course of a dated start read whose only hindrance was the name gets its start through the unchanged writer.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare x record; v jsonb; w jsonb; o record; v_cc text[] := '{}'; n int := 0; v_h record; v_done boolean; q text; sq text; x2 record; n_sec int := 0; v_f jsonb; v_w jsonb; v_started boolean := false; s int := 0;
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  if (select count(*) from pipeline.course_identity_decisions) <> 0 then raise exception 'test setup: the list is not empty'; end if;
  for x in
    with k as (select iso_alpha2 cc, id from ref.countries),
    c as (select co.id, co.provider_id, k.cc, g.evidence_id, e.source_url, t.output->>'text' tx, t.output->>'title' ti,
                 row_number() over (partition by co.provider_id order by co.id) rn
            from pipeline.coverage_course_pages g join catalogue.courses co on co.id = g.course_id and co.lifecycle_status = 'active'
            join catalogue.providers p on p.id = co.provider_id and p.lifecycle_status = 'active' join k on k.id = p.country_id
            join pipeline.evidence_artifacts e on e.id = g.evidence_id
            join lateral (select r.output from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash order by r.recorded_at desc limit 1) t on true
           where g.status = 'bound' and g.identity_basis = 'manual' and length(t.output->>'title') >= 20)
    select c.*, j.job_id from c
      left join lateral (select r.job_id from pipeline.reader_job_item_results r join pipeline.reader_jobs rj on rj.id = r.job_id and rj.route in ('fields_v1', 'crawl_page', 'reparse')
                          where r.evidence_id = c.evidence_id and r.route = 'fields_v1' and r.status = 'ok' and r.output->>'intake_status' = 'read' and r.output->'international_view' = 'true'::jsonb
                            and security.d74_job_mapping_active_v1(c.provider_id, r.job_id, 'intakes')
                            and not exists (select 1 from catalogue.course_intakes ci where ci.course_id = c.id and ci.status = 'active' and ci.start_date is not null)
                          order by r.recorded_at desc limit 1) j on true
     where c.rn <= 4 and (select i.reason from security.course_identity_outcome_v2(c.provider_id, c.evidence_id) i) = 'no_identity_proof'
     order by (j.job_id is not null) desc, c.cc, c.id limit 60
  loop
    exit when n >= 6 and cardinality(v_cc) >= 2 and v_started;
    if n >= 6 and x.cc = any (v_cc) and (v_started or x.job_id is null) then continue; end if;
    q := btrim(regexp_replace(x.ti, '\s+', ' ', 'g'));
    v := security.course_identity_decide_v1(x.id, x.evidence_id, q, 's2396 database test', 'Decider', 'Checker');
    select null::uuid evidence_id into x2; sq := null;
    if v->>'refused' = 'SECOND_PAGE_REQUIRED' then  -- the title does not print our name: another own page with a sentence of its own
      select e.id evidence_id, left(btrim(regexp_replace(p.txt, '\s+', ' ', 'g')), 60) q2 into x2 from pipeline.evidence_artifacts e cross join lateral security.signed_page_text_v1(e.id, e.content_hash) p
       where e.entity_id = x.provider_id and e.id <> x.evidence_id and e.storage_path is not null and e.valid_to is null and security.provider_page_host_v1(x.provider_id, e.source_url) = 'own' and length(btrim(regexp_replace(p.txt, '\s+', ' ', 'g'))) > 60 limit 1;
      continue when x2.evidence_id is null;
      sq := btrim(x2.q2); n_sec := n_sec + 1;
      if security.course_identity_decide_v1(x.id, x.evidence_id, q, 'r', 'Decider', 'Checker', true, x2.evidence_id, 'this second sentence is printed nowhere 2396')->>'refused' is distinct from 'SECOND_QUOTE_NOT_ON_ITS_PAGE' then raise exception '(3) an unprinted second sentence'; end if;
      v := security.course_identity_decide_v1(x.id, x.evidence_id, q, 's2396 database test', 'Decider', 'Checker', false, x2.evidence_id, sq);
    end if;
    if v->>'refused' is not null then
      if (v->>'refused') not in ('QUOTE_STANDS_ON_ANOTHER_COURSES_PAGE', 'PAGE_IS_ALSO_ANOTHER_COURSES', 'QUOTE_NOT_ON_THE_COPY', 'NOT_THE_COURSES_BOUND_PAGE', 'DOMESTIC_PAGE', 'NOT_THE_UNIVERSITYS_OWN_PAGE', 'COPY_NOT_READ') then
        raise exception '(2) an unknown refusal: %', v; end if;
      continue;
    end if;
    if (v->>'would_record')::boolean is distinct from true or exists (select 1 from pipeline.course_identity_decisions d where d.course_id = x.id) then raise exception '(2) the preview recorded or said nothing: %', v; end if;
    -- (3) refusals at this page
    if security.course_identity_decide_v1(x.id, x.evidence_id, q, 'r', 'Same', ' same ', true)->>'refused' is distinct from 'DECIDER_IS_THE_CHECKER' then raise exception '(3) one person decides and checks'; end if;
    if security.course_identity_decide_v1(x.id, x.evidence_id, 'this sentence is printed on no page 2394', 'r', 'Decider', 'Checker', true)->>'refused' is distinct from 'QUOTE_NOT_ON_THE_COPY' then raise exception '(3) an unprinted sentence'; end if;
    v := security.course_identity_decide_v1(x.id, x.evidence_id, q, 's2396 database test', 'Decider', 'Checker', true, x2.evidence_id, sq);
    select * into o from security.course_identity_outcome_v2(x.provider_id, x.evidence_id);
    if not (v->>'recorded')::boolean or o.outcome is distinct from 'matched' or o.course_id is distinct from x.id or o.basis is distinct from 'named_decision' or o.step is distinct from 4 then raise exception '(2) % gives %', v, to_jsonb(o); end if;
    if security.course_identity_decide_v1(x.id, x.evidence_id, q, 'r', 'Decider', 'Checker', true)->>'refused' is distinct from 'ALREADY_PROVED' then raise exception '(3) recorded twice'; end if;
    -- (4) the sentence has left the page
    if security.course_identity_named_v1(x.provider_id, x.source_url, replace(regexp_replace(x.tx, '\s+', ' ', 'g'), q, '')) is not null then raise exception '(4) proved without its sentence'; end if;
    -- (5) the unchanged writer now takes the start
    if x.job_id is not null and not v_started then
      -- the course is claimed as Admit now claims it (security.mdg_governed_begin_v1); a course another writer holds is left for the next one
      v_f := security.mdg_governed_begin_v1('s2396-test:' || x.id, array[x.id], array['intakes'], null);
      w := case when v_f->'claimed' ? x.id::text then security.reader_job_admit_intakes_v1(x.job_id, v_f || jsonb_build_object('scope_courses', jsonb_build_array(x.id))) else '{"rows": [], "why": "held by another writer"}'::jsonb end;
      perform security.mdg_governed_end_v1(v_f, 's2396_test');
      if w::text like '%identity_no_identity_proof%' then raise exception '(5) still no proof: %', left(w::text, 400); end if;
      if exists (select 1 from jsonb_array_elements(w->'rows') z where z->>'outcome' in ('admitted', 'month_only') and z->>'course_id' = x.id::text) then v_started := true; s := s + 1; else v_w := w; end if;
    end if;
    w := security.course_identity_decision_withdraw_v1((v->>'decision_id')::uuid, 's2396 database test', 'Decider');
    select * into o from security.course_identity_outcome_v2(x.provider_id, x.evidence_id);
    if not (w->>'withdrawn')::boolean or o.outcome is distinct from 'refuse' then raise exception '(2) after the withdrawal %', to_jsonb(o); end if;
    n := n + 1; if not x.cc = any (v_cc) then v_cc := v_cc || x.cc::text; end if;
  end loop;
  if n < 3 or cardinality(v_cc) < 2 then raise exception 'test setup: % pages in %', n, v_cc; end if;
  if not v_started then raise exception '(5) no start was taken; last answer %', left(v_w::text, 600); end if;

  -- (3) a held page, and a page that proves its course
  select g.course_id, g.evidence_id, i.reason into v_h from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active'
    cross join lateral security.course_identity_outcome_v2(c.provider_id, g.evidence_id) i where g.status = 'bound' and g.identity_basis in ('manual', 'exact_title') and i.outcome = 'hold' limit 1;
  if v_h.course_id is null then raise exception 'test setup: no held page'; end if;
  v := security.course_identity_decide_v1(v_h.course_id, v_h.evidence_id,
         (select left(btrim(regexp_replace(r.output->>'text', '\s+', ' ', 'g')), 40) from pipeline.reader_job_results r join pipeline.evidence_artifacts e on e.id = r.evidence_id and e.content_hash = r.evidence_sha256
           where r.evidence_id = v_h.evidence_id and r.route = 'page_text_v1' and r.status = 'ok' order by r.recorded_at desc limit 1), 'r', 'Decider', 'Checker', true);
  if v->>'refused' is null or exists (select 1 from pipeline.course_identity_decisions d where d.course_id = v_h.course_id) then raise exception '(3) a held page was decided: %', v; end if;
  perform set_config('request.jwt.claims', '{"role":"authenticated"}', true);
  if has_function_privilege('authenticated', 'security.course_identity_decide_v1(uuid,uuid,text,text,text,text,boolean,uuid,text)', 'execute') or has_table_privilege('authenticated', 'pipeline.course_identity_decisions', 'select') then raise exception '(3) open to a signed-in user'; end if;
  raise exception 'CF-DBTEST-PASSED s2396: % pages of % proved by a decision and refused again without it; % start taken by the unchanged writer; % of them with a second page; a held page (%) answers %', n, v_cc, s, n_sec, v_h.reason, v->>'refused';
end $t$;
