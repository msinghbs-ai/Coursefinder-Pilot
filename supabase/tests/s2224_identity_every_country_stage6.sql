-- Guards: CF-247 s2224 Identity-EveryCountry stage 6 (COORD-S1 release 349 §1; SS-Programme-Control 13:16): no audience or typed check ends in a quiet no-match. Run after the migration, then rolled back.
-- Through security.reader_job_admit_fees_v1 and security.reader_job_admit_intakes_v1 themselves, fee AND start each:
--   not_offered   an otherwise-valid signed reading (its bound page, identity matched to the course, the active settings version) of a university
--                 whose all.audience_patterns has not_offered entries, whose bound page matches one: NOT_OFFERED_TO_INTERNATIONAL /
--                 not_offered_to_international (the start reading is one the typed check holds, so it shows the audience comes first and the typed
--                 check no longer drops a reading unlisted); when today's configuration marks no such page with a usable reading, the university's
--                 active list gains one not_offered word printed on its first such course's bound page (fixture, inside this transaction only);
--   unread        the same university, a bound page with no fenced page text: AUDIENCE_UNREAD / audience_unread (today's draft read null there);
--   invalid       the same not_offered case after the university's list gains an entry that is not a regular expression (fixture, inside this
--                 transaction only): AUDIENCE_PATTERN_INVALID / audience_pattern_invalid;
--   view          a declared international view (a copy other than the bound page, claiming the international view, identity step 1) whose signed
--                 course page matches a not_offered entry given to its university inside this transaction only (fixture: one word printed on that
--                 course page and not on its sibling's): INTERNATIONAL_VIEW_CONTRADICTED;
--   sibling       the declared view of another course of that university, whose page does not print that word: not held by the audience check;
--   control       one positive control each, written under its own fence inside this transaction: an admitted fee row and an admitted start row,
--                 each read back.
-- The not_offered and unread cases are chosen by query each run (the first course by code whose page has that audience outcome today); the view,
-- sibling and control cases from named codes (codes in this test only; the migration names none). A case with no
-- course, page or job, or a writer list that comes back empty or null for the case, fails the test. The exact set of distinct cases is asserted.
-- Cost line: the database time of the audience check over the university's bound pages (candidate count and milliseconds), as numbers only.
-- Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_syd uuid; v_vp uuid; c record; x jsonb; v_out jsonb; v_f jsonb; v_oc text; v_id uuid; v_n int; v_t0 timestamptz; v_ms numeric;
  v_res jsonb := '{}'::jsonb; bad jsonb := '[]'::jsonb; v_try jsonb := '[]'::jsonb; v_word text; v_got text[]; v_cost jsonb;
  v_nof_fee jsonb; v_nof_start jsonb; v_a int; v_b int; v_nof_word text;
begin
  -- the university with not_offered entries today (configuration), found by its entries, not by name
  select r.provider_id into v_syd from pipeline.reader_rules r
   where r.scope = 'provider' and r.field = 'all' and r.rule_key = 'audience_patterns' and r.state = 'active' and r.retired_at is null
     and exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(r.value) = 'array' then r.value else '[]'::jsonb end) e
                  where lower(btrim(split_part(e, '=', 1))) = 'not_offered')
     and exists (select 1 from catalogue.courses k where k.provider_id = r.provider_id and upper(k.course_code) = '053863C')
   limit 1;
  if v_syd is null then raise exception 's2224 stage 6 test FAILED · no university with not_offered entries holds the named courses'; end if;

  -- cost line: the audience check over every bound page of that university
  v_t0 := clock_timestamp();
  select count(*), count(*) filter (where o->>'outcome' = 'not_offered'), count(*) filter (where o->>'outcome' = 'unread') into v_n, v_a, v_b
    from (select security.page_audience_outcome_v1(k.provider_id, g.evidence_id) o from catalogue.courses k
            join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
           where k.provider_id = v_syd and k.lifecycle_status = 'active') z;
  v_ms := round(extract(epoch from clock_timestamp() - v_t0) * 1000);
  v_cost := jsonb_build_object('candidates', v_n, 'not_offered', v_a, 'unread', v_b, 'ms', v_ms);

  -- the not_offered cases need a page of that university that its configuration marks not_offered and that has a usable fee and start reading
  -- (the conditions below). When today's configuration gives none, its active entry list gains, inside this transaction only, one not_offered
  -- word printed on the bound page of its first such course by code (fixture, rolled back), so the writers' hold is still shown on live readings.
  if not exists (
      select 1 from catalogue.courses k join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
       where k.provider_id = v_syd and k.lifecycle_status = 'active'
         and security.page_audience_outcome_v1(k.provider_id, g.evidence_id)->>'outcome' = 'not_offered'
         and (select bool_and(security.d74_job_mapping_active_v1(k.provider_id, u.job_id, u.module)) from (
                (select r.job_id, 'fees' module from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
                    and jsonb_typeof(r.output->'fee') = 'object' and r.output->'cricos_codes' = jsonb_build_array(k.course_code) order by r.recorded_at desc limit 1)
                union all
                (select r.job_id, 'intakes' from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
                    and r.output->>'intake_status' = 'read' and r.output->'cricos_codes' = jsonb_build_array(k.course_code) order by r.recorded_at desc limit 1)) u
              having count(*) = 2)
         -- release 390 §2: the start reading is one the typed check holds (it shows the audience acts first and the typed hold is named)
         and exists (select 1 from (select r.job_id, r.output from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
                    and r.output->>'intake_status' = 'read' and r.output->'cricos_codes' = jsonb_build_array(k.course_code) order by r.recorded_at desc limit 1) q
               cross join lateral jsonb_array_elements(case when jsonb_typeof(q.output->'intakes') = 'array' then q.output->'intakes' else '[]'::jsonb end) with ordinality y(v, ord)
              where not coalesce(security.typed_allows_v1(q.job_id, g.evidence_id, k.id, k.provider_id, 'intakes', y.ord::int, y.v->>'date'), false))) then
    select m[1] into v_nof_word
      from catalogue.courses k join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
      cross join lateral (select i.outcome, i.course_id from security.course_identity_outcome_v2(k.provider_id, g.evidence_id) i limit 1) idn
      join pipeline.reader_job_results t on t.evidence_id = g.evidence_id and t.route = 'page_text_v1' and t.status = 'ok'
       and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = t.evidence_id and i.route = t.route and i.result_reader_version = t.reader_version and i.fenced)
      cross join lateral regexp_matches(t.output->>'text', '\y([A-Za-z]{9,})\y', 'g') m
     where k.provider_id = v_syd and k.lifecycle_status = 'active' and idn.outcome = 'matched' and idn.course_id = k.id
       and security.page_audience_outcome_v1(k.provider_id, g.evidence_id) is null
       and (select bool_and(security.d74_job_mapping_active_v1(k.provider_id, u.job_id, u.module)) from (
              (select r.job_id, 'fees' module from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
                  and jsonb_typeof(r.output->'fee') = 'object' and r.output->'cricos_codes' = jsonb_build_array(k.course_code) order by r.recorded_at desc limit 1)
              union all
              (select r.job_id, 'intakes' from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
                  and r.output->>'intake_status' = 'read' and r.output->'cricos_codes' = jsonb_build_array(k.course_code) order by r.recorded_at desc limit 1)) u
            having count(*) = 2)
       and exists (select 1 from (select r.job_id, r.output from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
                    and r.output->>'intake_status' = 'read' and r.output->'cricos_codes' = jsonb_build_array(k.course_code) order by r.recorded_at desc limit 1) q
               cross join lateral jsonb_array_elements(case when jsonb_typeof(q.output->'intakes') = 'array' then q.output->'intakes' else '[]'::jsonb end) with ordinality y(v, ord)
              where not coalesce(security.typed_allows_v1(q.job_id, g.evidence_id, k.id, k.provider_id, 'intakes', y.ord::int, y.v->>'date'), false))
     order by upper(k.course_code), length(m[1]) desc, m[1] limit 1;
    if v_nof_word is not null then
      update pipeline.reader_rules r set value = r.value || jsonb_build_array('not_offered=' || v_nof_word)
       where r.scope = 'provider' and r.provider_id = v_syd and r.field = 'all' and r.rule_key = 'audience_patterns' and r.state = 'active';
    end if;
  end if;
  v_cost := v_cost || jsonb_build_object('not_offered_fixture_word', v_nof_word);

  -- fee and start cases, each the first active course of that university (by its code) whose bound page's audience outcome today is the one the
  -- case tests (not_offered or unread), whose newest reading of that kind on its bound page prints exactly its own register code and whose identity
  -- outcome is matched to it. Chosen by query each run, not by fixed codes: the configuration and the page-text reads move (29 Dec 2026, release
  -- 385 §2: on 28 Dec 2026 the university's audience_patterns were replaced and a fenced text read reached the first unread page, so the fixed
  -- codes chosen read-only on 28 Dec no longer held the outcomes they named).
  for x in select * from jsonb_array_elements(jsonb_build_array(
      jsonb_build_object('label', 'fee:not_offered', 'kind', 'fee', 'outcome', 'not_offered'),
      jsonb_build_object('label', 'start:not_offered', 'kind', 'start', 'outcome', 'not_offered'),
      jsonb_build_object('label', 'fee:unread', 'kind', 'fee', 'outcome', 'unread'),
      jsonb_build_object('label', 'start:unread', 'kind', 'start', 'outcome', 'unread')))
  loop
    select k.id course_id, k.provider_id, k.course_code, g.evidence_id, rr.job_id into c
      from catalogue.courses k
      join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
      cross join lateral (select r.job_id, r.output from pipeline.reader_job_item_results r
                           where r.evidence_id = g.evidence_id and r.status = 'ok'
                             and case when x->>'kind' = 'fee' then jsonb_typeof(r.output->'fee') = 'object' else r.output->>'intake_status' = 'read' end
                           order by r.recorded_at desc limit 1) rr
      cross join lateral (select i.outcome, i.course_id from security.course_identity_outcome_v2(k.provider_id, g.evidence_id) i limit 1) idn
     where k.provider_id = v_syd and k.lifecycle_status = 'active'
       and security.page_audience_outcome_v1(k.provider_id, g.evidence_id)->>'outcome' = x->>'outcome'
       and rr.output->'cricos_codes' = jsonb_build_array(k.course_code) and idn.outcome = 'matched' and idn.course_id = k.id
       and security.d74_job_mapping_active_v1(k.provider_id, rr.job_id, case when x->>'kind' = 'fee' then 'fees' else 'intakes' end)
       and (x->>'label' <> 'start:not_offered' or exists (select 1 from (select r.job_id, r.output from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
                      and r.output->>'intake_status' = 'read' and r.output->'cricos_codes' = jsonb_build_array(k.course_code) order by r.recorded_at desc limit 1) q
                 cross join lateral jsonb_array_elements(case when jsonb_typeof(q.output->'intakes') = 'array' then q.output->'intakes' else '[]'::jsonb end) with ordinality y(v, ord)
                where not coalesce(security.typed_allows_v1(q.job_id, g.evidence_id, k.id, k.provider_id, 'intakes', y.ord::int, y.v->>'date'), false)))
     order by upper(k.course_code) limit 1;
    if c.course_id is null then v_res := v_res || jsonb_build_object(x->>'label', 'no_case'); continue; end if;
    -- release 390 §2 (S1-Acceptance 05:47 §3): the start:not_offered reading is one the typed check holds; asserted, not only chosen
    if x->>'label' = 'start:not_offered' and not exists (
        select 1 from pipeline.reader_job_item_results r
         cross join lateral jsonb_array_elements(case when jsonb_typeof(r.output->'intakes') = 'array' then r.output->'intakes' else '[]'::jsonb end) with ordinality y(v, ord)
         where r.job_id = c.job_id and r.evidence_id = c.evidence_id and r.status = 'ok'
           and not coalesce(security.typed_allows_v1(c.job_id, c.evidence_id, c.course_id, c.provider_id, 'intakes', y.ord::int, y.v->>'date'), false)) then
      raise exception 's2224 stage 6 test FAILED · start:not_offered % is not a reading the typed check holds', c.course_code;
    end if;
    if x->>'kind' = 'fee' then
      v_out := security.reader_job_admit_fees_v1(c.job_id, jsonb_build_object('scope_courses', jsonb_build_array(c.course_id)));
      v_oc := coalesce((select string_agg(distinct coalesce(w->>'outcome', '?') || coalesce(':' || (w->>'reason'), ''), ',')
                          from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w where w->>'course_id' = c.course_id::text),
                       (select 'held:' || string_agg(distinct h->>'reason', ',')
                          from jsonb_array_elements(coalesce(v_out->'page_fee_year_held', '[]'::jsonb)) h where h->>'course_id' = c.course_id::text),
                       'empty');
      if x->>'label' = 'fee:not_offered' then v_nof_fee := jsonb_build_object('course_id', c.course_id, 'job', c.job_id); end if;
    else
      v_out := security.reader_job_admit_intakes_v1(c.job_id, jsonb_build_object('scope_courses', jsonb_build_array(c.course_id)));
      v_oc := coalesce((select string_agg(distinct coalesce(w->>'outcome', '?') || coalesce(':' || (w->>'reason'), ''), ',')
                          from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w where w->>'course_id' = c.course_id::text), 'empty');
      if x->>'label' = 'start:not_offered' then v_nof_start := jsonb_build_object('course_id', c.course_id, 'job', c.job_id); end if;
    end if;
    v_res := v_res || jsonb_build_object(x->>'label', c.course_code || '>' || left(v_oc, 80));
  end loop;

  -- the declared international view and its sibling: two courses of one university read through a declared view of each (a copy other than the
  -- bound page, claiming the international view, printing exactly the own register code), the university given a not_offered entry inside this
  -- transaction only: one word printed on the first course's bound page and not on the sibling's
  for c in
    select k.id course_id, k.provider_id, k.course_code, rr.job_id, rr.evidence_id view_id, g.evidence_id bound_id, q.o
      from (values ('064466C', 1), ('050336F', 2)) q(code, o)
      join catalogue.courses k on upper(k.course_code) = q.code and k.lifecycle_status = 'active'
      join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
      cross join lateral (select r.job_id, r.evidence_id from pipeline.reader_job_item_results r
                           where r.evidence_id in (select e.id from pipeline.evidence_artifacts e where e.entity_id in (k.id, k.provider_id))
                             and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object' and r.evidence_id is distinct from g.evidence_id
                             and r.output->'cricos_codes' = jsonb_build_array(k.course_code)
                             and security.field_view_bound_course_v1('fees', r.job_id, r.evidence_id, r.output) = k.id
                             and security.d74_job_mapping_active_v1(k.provider_id, r.job_id, 'fees')
                           order by r.recorded_at desc limit 1) rr
     order by q.o
  loop
    v_try := v_try || jsonb_build_object('code', c.course_code, 'course_id', c.course_id, 'provider_id', c.provider_id, 'job', c.job_id, 'view', c.view_id, 'bound', c.bound_id);
  end loop;
  if jsonb_array_length(v_try) <> 2 or (v_try->0->>'provider_id') is distinct from (v_try->1->>'provider_id') then
    v_res := v_res || jsonb_build_object('fee:view', 'no_case', 'fee:sibling', 'no_case');
  else
    v_vp := (v_try->0->>'provider_id')::uuid;
    select w into v_word from (
      select m[1] w from pipeline.reader_job_results r cross join lateral regexp_matches(r.output->>'text', '\y([A-Za-z]{9,})\y', 'g') m
       where r.evidence_id = (v_try->0->>'bound')::uuid and r.route = 'page_text_v1' and r.status = 'ok'
         and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
      ) a
     where not exists (select 1 from pipeline.reader_job_results r2 where r2.evidence_id = (v_try->1->>'bound')::uuid and r2.route = 'page_text_v1' and r2.status = 'ok'
                         and r2.output->>'text' ~* ('\y' || a.w || '\y'))
     order by length(a.w) desc, a.w limit 1;
    if v_word is null then
      v_res := v_res || jsonb_build_object('fee:view', 'no_case', 'fee:sibling', 'no_case');
    else
      update pipeline.reader_rules r set state = 'retired', retired_at = now()
       where r.scope = 'provider' and r.provider_id = v_vp and r.field = 'all' and r.rule_key = 'audience_patterns' and r.state = 'active';
      insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
      values ('provider', v_vp, 'all', 'audience_patterns', jsonb_build_array('not_offered=' || v_word), 'active', 's2224 stage 6 test fixture (rolled back)');
      for x in select * from jsonb_array_elements(v_try) loop
        v_out := security.reader_job_admit_fees_v1((x->>'job')::uuid, jsonb_build_object('scope_courses', jsonb_build_array(x->>'course_id')));
        v_oc := coalesce((select string_agg(distinct coalesce(w->>'outcome', '?') || coalesce(':' || (w->>'reason'), ''), ',')
                            from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w where w->>'course_id' = x->>'course_id'),
                         (select 'held:' || string_agg(distinct h->>'reason', ',')
                            from jsonb_array_elements(coalesce(v_out->'page_fee_year_held', '[]'::jsonb)) h where h->>'course_id' = x->>'course_id'),
                         'empty');
        v_res := v_res || jsonb_build_object(case when x->>'code' = v_try->0->>'code' then 'fee:view' else 'fee:sibling' end, (x->>'code') || '>' || left(v_oc, 80));
      end loop;
    end if;
  end if;

  -- the invalid pattern: the not_offered university's list gains an entry that is not a regular expression (fixture), then the not_offered
  -- fee and start cases run again
  update pipeline.reader_rules r set value = jsonb_build_array('not_offered=(') || r.value
   where r.scope = 'provider' and r.provider_id = v_syd and r.field = 'all' and r.rule_key = 'audience_patterns' and r.state = 'active';
  get diagnostics v_n = row_count;
  if v_n <> 1 or v_nof_fee is null then v_res := v_res || jsonb_build_object('fee:invalid', 'no_case');
  else
    v_out := security.reader_job_admit_fees_v1((v_nof_fee->>'job')::uuid, jsonb_build_object('scope_courses', jsonb_build_array(v_nof_fee->>'course_id')));
    v_res := v_res || jsonb_build_object('fee:invalid', coalesce((select 'held:' || string_agg(distinct h->>'reason', ',')
                          from jsonb_array_elements(coalesce(v_out->'page_fee_year_held', '[]'::jsonb)) h where h->>'course_id' = v_nof_fee->>'course_id'),
                       (select string_agg(distinct coalesce(w->>'outcome', '?') || coalesce(':' || (w->>'reason'), ''), ',')
                          from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w where w->>'course_id' = v_nof_fee->>'course_id'), 'empty'));
  end if;
  if v_n <> 1 or v_nof_start is null then v_res := v_res || jsonb_build_object('start:invalid', 'no_case');
  else
    v_out := security.reader_job_admit_intakes_v1((v_nof_start->>'job')::uuid, jsonb_build_object('scope_courses', jsonb_build_array(v_nof_start->>'course_id')));
    v_res := v_res || jsonb_build_object('start:invalid', coalesce((select string_agg(distinct coalesce(w->>'outcome', '?') || coalesce(':' || (w->>'reason'), ''), ',')
                          from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w where w->>'course_id' = v_nof_start->>'course_id'), 'empty'));
  end if;

  -- positive controls, each under its own fence inside this transaction (chosen read-only on 28 Dec 2026: the bound page prints only the course's
  -- own register code, the newest reading is read with the active settings version, and nothing is held for that year or date, so a write is a new row)
  v_oc := null;
  for x in select jsonb_build_object('code', v.code) from (values ('103152E', 1), ('117391H', 2), ('108360A', 3)) v(code, o) order by v.o loop
    select k.id course_id, (select r.job_id from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
                              and jsonb_typeof(r.output->'fee') = 'object' order by r.recorded_at desc limit 1) job_id into c
      from catalogue.courses k join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
     where upper(k.course_code) = x->>'code' and k.lifecycle_status = 'active' limit 1;
    if c.course_id is null or c.job_id is null then continue; end if;
    v_f := security.mdg_governed_begin_v1('s2224-stage6-test:' || c.course_id, array[c.course_id], array['fees'], null);
    if not (coalesce(v_f->'claimed', '[]'::jsonb) ? c.course_id::text) then continue; end if;
    v_out := security.reader_job_admit_fees_v1(c.job_id, v_f || jsonb_build_object('scope_courses', jsonb_build_array(c.course_id)));
    select (w->>'fee_id')::uuid into v_id from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w
     where w->>'course_id' = c.course_id::text and w->>'outcome' = 'admitted' and w->>'fee_id' is not null limit 1;
    if v_id is not null and exists (select 1 from catalogue.course_fees f where f.id = v_id and f.course_id = c.course_id and f.status = 'active' and f.evidence_id is not null) then
      v_oc := (x->>'code') || '>admitted:' || left(v_id::text, 8); exit;
    end if;
  end loop;
  v_res := v_res || jsonb_build_object('fee:control', coalesce(v_oc, 'none'));
  v_oc := null;
  for x in select jsonb_build_object('code', v.code) from (values ('002701K', 1), ('121502E', 2), ('080522M', 3), ('107364E', 4), ('0101000', 5)) v(code, o) order by v.o loop
    select k.id course_id, rr.job_id into c
      from catalogue.courses k join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
      cross join lateral (select r.job_id from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
                            and r.output->>'intake_status' = 'read' order by r.recorded_at desc limit 1) rr
     where upper(k.course_code) = x->>'code' and k.lifecycle_status = 'active' limit 1;
    if c.course_id is null or c.job_id is null then continue; end if;
    v_f := security.mdg_governed_begin_v1('s2224-stage6-test:' || c.course_id, array[c.course_id], array['intakes'], null);
    if not (coalesce(v_f->'claimed', '[]'::jsonb) ? c.course_id::text) then continue; end if;
    v_out := security.reader_job_admit_intakes_v1(c.job_id, v_f || jsonb_build_object('scope_courses', jsonb_build_array(c.course_id)));
    select (w->>'intake_id')::uuid into v_id from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w
     where w->>'course_id' = c.course_id::text and w->>'outcome' in ('admitted', 'month_only') and w->>'intake_id' is not null limit 1;
    if v_id is not null and exists (select 1 from catalogue.course_intakes i where i.id = v_id and i.course_id = c.course_id and i.status = 'active' and i.evidence_id is not null) then
      v_oc := (x->>'code') || '>admitted:' || left(v_id::text, 8); exit;
    end if;
    v_try := v_try || jsonb_build_object('start_control_try', (x->>'code') || '>' || coalesce((select string_agg(distinct coalesce(w->>'outcome', '?') || coalesce(':' || (w->>'reason'), ''), ',')
                       from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w where w->>'course_id' = c.course_id::text), 'empty'));
  end loop;
  v_res := v_res || jsonb_build_object('start:control', coalesce(v_oc, 'none'));

  -- expectations: each case present, not empty, with its own named outcome (the case's only outcome for that course)
  for x in select jsonb_build_object('k', e.key, 'v', e.value #>> '{}') from jsonb_each(v_res) e loop
    v_oc := case x->>'k'
              when 'fee:not_offered' then '>held:NOT_OFFERED_TO_INTERNATIONAL$'
              when 'start:not_offered' then '>held:not_offered_to_international$'
              when 'fee:unread' then '>held:AUDIENCE_UNREAD$'
              when 'start:unread' then '>held:audience_unread$'
              when 'fee:invalid' then '^held:AUDIENCE_PATTERN_INVALID$'
              when 'start:invalid' then '^held:audience_pattern_invalid$'
              when 'fee:view' then '>held:INTERNATIONAL_VIEW_CONTRADICTED$'
              when 'fee:sibling' then '>(?!.*(AUDIENCE_|INTERNATIONAL_VIEW_|NOT_OFFERED_|IDENTITY_|MAPPING_)).+$'
              when 'fee:control' then '>admitted:'
              when 'start:control' then '>admitted:'
              else '^unexpected case$' end;
    if x->>'v' in ('no_case', 'none') or x->>'v' ~ '(^|>)empty$' then
      bad := bad || to_jsonb((x->>'k') || ' ' || (x->>'v'));
    elsif x->>'k' = 'fee:sibling' then
      if x->>'v' ~ '(AUDIENCE_|INTERNATIONAL_VIEW_|NOT_OFFERED_|IDENTITY_|MAPPING_)' then bad := bad || to_jsonb((x->>'k') || ' ' || (x->>'v')); end if;
    elsif x->>'v' !~ v_oc then
      bad := bad || to_jsonb((x->>'k') || ' ' || (x->>'v'));
    end if;
  end loop;
  v_got := array(select k from jsonb_object_keys(v_res) k order by 1);
  if v_got <> array['fee:control', 'fee:invalid', 'fee:not_offered', 'fee:sibling', 'fee:unread', 'fee:view',
                    'start:control', 'start:invalid', 'start:not_offered', 'start:unread'] then
    bad := bad || jsonb_build_object('why', 'case set differs', 'got', to_jsonb(v_got)); end if;

  if jsonb_array_length(bad) > 0 then
    raise exception 's2224 stage 6 test FAILED · %', jsonb_build_object('bad', bad, 'cases', v_res, 'cost', v_cost, 'word', v_word, 'tries', v_try)::text;
  end if;
  raise exception 'CF-DBTEST-PASSED s2224 stage 6 · %', jsonb_build_object('cases', v_res, 'cost', v_cost)::text;
end $t$;
