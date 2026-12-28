-- Guards: CF-247 s2224 Identity-EveryCountry stage 5 (COORD-S1 release 347 §2 and §3, 348 §1): identity fails closed in the fee writer. Run after the migration, then rolled back.
-- The strict test, through security.reader_job_admit_fees_v1 itself. Every case is one active course, its bound page, and the newest fields
-- reading with a fee on that page; the writer runs on that job scoped to the case course, and the case gives the writer's outcome for it.
--   the release 340 §3 cases (as corrected by 346 §1): each refuse or held case must give its own named reason; each pass case must be matched
--   by identity and never held by identity;
--   the release 347 §3 signed cases, real pages chosen by what they print (codes named in this test only, the migration names none):
--     own code plus another active course's code; own code plus a code on no course here; own code plus an inactive code (fixture: the other
--     course's registration made inactive inside this transaction); a shared code (fixture: the course's own code also registered to a second
--     active course of the same university, on a page that prints neither an own code nor the course's exact name);
--   an inactive fees settings version must be listed by name (MAPPING_VERSION_NOT_ACTIVE), never left out as not_in_writer;
--   one positive control: a pass case written under its own fence inside this transaction (outcome admitted, its fee row read back).
-- The exact set of distinct requested cases is asserted; a case with no course, page or job fails the test (left joins, never skipped).
-- Part 2 (release 348 §1): the six D74 functions read d74.proof_provider_types and keep no fixed list; the setting holds today's two values.
-- Release 372 §2 (COORD-S1 28 Dec 2026 23:05, S1-Acceptance 22:50 (7)): five cases rest on configuration that is not live before merge, so each
-- is given a fixture value inside this transaction only and named fixture-proved in the result ("fixtures"):
--   ANU 096442B and Southern Cross 022342G: all.register_code_absent_patterns (registered by this migration, so no live row can exist yet), one
--   pattern each over the wording its own bound page prints (a "CRICOS code" heading followed by "NO CRICOS"; an annual-fees table whose CRICOS
--   column reads N/A);
--   Swinburne 079150M and 092696A, Sydney 108337M: an all.audience_patterns not_offered entry over the sentence the bound page prints, added only
--   when the university's live entries do not already hold the page (then the case is named configuration-proved, not fixture-proved).
-- 019182M is read on its newest fee reading made under an active fees settings version (its newest reading of all is under a retired version,
-- which 061457F already covers).
-- Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  c record; v_out jsonb; v_res jsonb := '[]'::jsonb; bad jsonb := '[]'::jsonb; x jsonb; o record; v_oc text; v_f jsonb; v_fee uuid; v_n int;
  v_expected text[]; v_got text[]; v_ctl jsonb := '[]'::jsonb;
  v_fix jsonb := '[]'::jsonb; v_cfg jsonb := '[]'::jsonb; fx record; v_cur jsonb;
begin
  -- the release 347 §3 signed cases: real pages, chosen read-only on 28 Dec 2026 by what their newest fee reading prints (cricos_codes):
  --   055178G prints its own code and 088320A (another active course's registration at the same university);
  --   117342F prints its own code and 117343E (another active course's registration; made inactive below, inside this transaction);
  --   0102134 prints its own code and 1086779 (on no course of the university);
  --   000443F prints only its own code (its own-code identifier is shorter than the token floor); below, inside this transaction, the same code is
  --   also registered to a second active course of the university with the same name, so the code is shared and steps 2 and 3 cannot resolve it
  v_res := jsonb_build_array(jsonb_build_object('label', 'own_plus_active', 'code', '055178G'), jsonb_build_object('label', 'own_plus_inactive', 'code', '117342F'),
                             jsonb_build_object('label', 'own_plus_unmatched', 'code', '0102134'), jsonb_build_object('label', 'shared_code', 'code', '000443F'));
  -- fixtures (inside this transaction only)
  update catalogue.course_registrations cr set status = 'inactive'
   where cr.status = 'active' and upper(btrim(cr.registration_code)) = '117343E'
     and cr.course_id in (select k.id from catalogue.courses k where upper(k.course_code) = '117343E' and k.lifecycle_status = 'active');
  get diagnostics v_n = row_count;
  if v_n <> 1 then bad := bad || jsonb_build_object('c', 'own_plus_inactive', 'why', 'fixture: registrations made inactive ' || v_n); end if;
  with a as (select k.id, k.provider_id, k.canonical_title from catalogue.courses k where upper(k.course_code) = '000443F' and k.lifecycle_status = 'active'),
       b as (select k2.id from catalogue.courses k2, a where k2.provider_id = a.provider_id and k2.lifecycle_status = 'active' and k2.id <> a.id order by k2.course_code limit 1),
       t as (update catalogue.courses k set canonical_title = a.canonical_title from a, b where k.id = b.id returning k.id)
  insert into catalogue.course_registrations (course_id, scheme, registration_code, country_id, status)
  select t.id, cr.scheme, cr.registration_code, cr.country_id, 'active'
    from t, a join catalogue.course_registrations cr on cr.course_id = a.id and cr.status = 'active' and upper(btrim(cr.registration_code)) = '000443F';
  get diagnostics v_n = row_count;
  if v_n <> 1 then bad := bad || jsonb_build_object('c', 'shared_code', 'why', 'fixture: shared registrations added ' || v_n); end if;

  -- release 372 §2 fixtures (inside this transaction only): the wording each case's own bound page prints
  for fx in select * from (values
      ('096442B', 'register_code_absent_patterns', 'CRICOS[[:space:]]+code[[:space:]]+NO[[:space:]]+CRICOS'),
      ('022342G', 'register_code_absent_patterns', 'Fees[[:blank:]]+CRICOS[[:blank:]]*\r?\n[^\n]*[[:blank:]]N/A[[:blank:]]*\r?\n'),
      ('079150M', 'audience_patterns', 'not_offered=This[[:space:]]+course[[:space:]]+is[[:space:]]+only[[:space:]]+available[[:space:]]+for[[:space:]]+domestic[[:space:]]+students'),
      ('092696A', 'audience_patterns', 'not_offered=not[[:space:]]+available[[:space:]]+to[[:space:]]+on-shore[[:space:]]+international[[:space:]]+students'),
      ('108337M', 'audience_patterns', 'not_offered=Not[[:space:]]+available[[:space:]]+to[[:space:]]+student[[:space:]]+visa[[:space:]]+holders')) v(code, rule_key, pat)
  loop
    select k.provider_id, g.evidence_id into c from catalogue.courses k join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
     where upper(k.course_code) = fx.code and k.lifecycle_status = 'active' limit 1;
    if c.provider_id is null then bad := bad || jsonb_build_object('c', fx.code, 'why', 'fixture: no course or bound page'); continue; end if;
    if fx.rule_key = 'audience_patterns' and security.page_audience_outcome_v1(c.provider_id, c.evidence_id)->>'outcome' = 'not_offered' then
      v_cfg := v_cfg || to_jsonb(fx.code); continue;
    end if;
    v_cur := security.reader_rule_v1(c.provider_id, 'all', fx.rule_key, '[]'::jsonb);
    if jsonb_typeof(v_cur) is distinct from 'array' then v_cur := '[]'::jsonb; end if;
    update pipeline.reader_rules r set state = 'retired', retired_at = now()
     where r.scope = 'provider' and r.provider_id = c.provider_id and r.field = 'all' and r.rule_key = fx.rule_key and r.state = 'active';
    insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
    values ('provider', c.provider_id, 'all', fx.rule_key, v_cur || to_jsonb(fx.pat), 'active', 's2224 stage 5 test fixture, release 372 §2 (rolled back)');
    v_fix := v_fix || to_jsonb(fx.code);
  end loop;

  -- the release 340 §3 cases and their named outcome (346 §1: Sunshine Coast 099037B held at the band)
  v_res := v_res || (select jsonb_agg(jsonb_build_object('label', 'r340:' || v.code, 'code', v.code)) from (values
    ('009982F'),('029878G'),('069701A'),('103208E'),('121326E'),('099037B'),('061457F'),('079150M'),('092696A'),('078847G'),('076916E'),
    ('096442B'),('022342G'),('023939C'),('019182M'),('074185G'),('084691F'),('008426J'),('108337M')) v(code));

  -- run each case through the writer (no fence: a case that reaches the write stops at the write fence, which this test reads as "reaches the write")
  for x in select * from jsonb_array_elements(v_res) loop
    select k.id course_id, k.provider_id, g.evidence_id,
           (select r.job_id from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
              and jsonb_typeof(r.output->'fee') = 'object'
              and (x->>'code' <> '019182M' or security.d74_job_mapping_active_v1(k.provider_id, r.job_id, 'fees'))
            order by r.recorded_at desc limit 1) job_id,
           (select count(*) from catalogue.courses k3 where upper(k3.course_code) = x->>'code' and k3.lifecycle_status = 'active') n
      into c
      from (select 1) one
      left join catalogue.courses k on upper(k.course_code) = x->>'code' and k.lifecycle_status = 'active'
      left join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
     limit 1;
    if x->>'code' is null or c.course_id is null or c.n <> 1 or c.evidence_id is null or c.job_id is null then
      v_oc := 'no_case';
      o := null;
    else
      select i.outcome, i.reason, i.course_id, i.step into o from security.course_identity_outcome_v2(c.provider_id, c.evidence_id) i;
      v_out := security.reader_job_admit_fees_v1(c.job_id, jsonb_build_object('scope_courses', jsonb_build_array(c.course_id)));
      v_oc := coalesce((select string_agg(distinct coalesce(w->>'outcome', '?') || coalesce(':' || (w->>'reason'), ''), ',')
                          from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w where w->>'course_id' = c.course_id::text),
                       (select 'held:' || string_agg(distinct (h->>'reason') || coalesce(':' || (h->>'detail'), ''), ',')
                          from jsonb_array_elements(coalesce(v_out->'page_fee_year_held', '[]'::jsonb)) h where h->>'course_id' = c.course_id::text),
                       'not_in_writer');
    end if;
    v_res := (select jsonb_agg(case when e->>'label' = x->>'label'
                                    then e || jsonb_build_object('id', coalesce(o.outcome, '-') || coalesce(':' || o.reason, '') || coalesce(':' || o.step, '')
                                                                       || case when o.course_id is not null and o.course_id <> c.course_id then ':other' else '' end,
                                                                 'out', left(v_oc, 90))
                                    else e end) from jsonb_array_elements(v_res) e);
  end loop;

  -- expectations
  for x in select * from jsonb_array_elements(v_res) loop
    if x->>'out' = 'no_case' then bad := bad || jsonb_build_object('c', x->>'label', 'why', 'no course, bound page or fee job'); continue; end if;
    if x->>'out' = 'not_in_writer' then bad := bad || jsonb_build_object('c', x->>'label', 'why', 'not in the writer (left out unnamed)'); continue; end if;
    v_oc := case x->>'label'
              when 'own_plus_active' then 'held:IDENTITY_HELD:contradiction_other_active_code'
              when 'own_plus_inactive' then 'held:IDENTITY_HELD:contradiction_inactive_code'
              when 'own_plus_unmatched' then 'held:IDENTITY_HELD:contradiction_unmatched_code'
              when 'shared_code' then 'held:IDENTITY_HELD:ambiguous_shared_code'
              when 'r340:099037B' then 'held:FEE_OUTSIDE_LEVEL_BAND'
              when 'r340:061457F' then 'held:MAPPING_VERSION_NOT_ACTIVE'
              when 'r340:078847G' then 'held:IDENTITY_'
              when 'r340:076916E' then 'held:IDENTITY_'
              when 'r340:096442B' then 'held:IDENTITY_HELD:register_code_absent_stated'
              when 'r340:022342G' then 'held:IDENTITY_HELD:register_code_absent_stated'
              when 'r340:079150M' then 'held:NOT_OFFERED_TO_INTERNATIONAL'
              when 'r340:092696A' then 'held:NOT_OFFERED_TO_INTERNATIONAL'
              when 'r340:023939C' then 'held:NOT_OFFERED_TO_INTERNATIONAL'
              when 'r340:019182M' then 'held:NOT_OFFERED_TO_INTERNATIONAL'
              when 'r340:074185G' then 'held:NOT_OFFERED_TO_INTERNATIONAL'
              when 'r340:084691F' then 'held:NOT_OFFERED_TO_INTERNATIONAL'
              when 'r340:008426J' then 'held:NOT_OFFERED_TO_INTERNATIONAL'
              when 'r340:108337M' then 'held:NOT_OFFERED_TO_INTERNATIONAL'
              else 'pass' end;
    if v_oc = 'pass' then
      if x->>'id' !~ '^matched:' or x->>'id' ~ ':other$' then bad := bad || jsonb_build_object('c', x->>'label', 'why', 'pass case not matched to the course: ' || (x->>'id')); end if;
      if x->>'out' ~ 'IDENTITY_' then bad := bad || jsonb_build_object('c', x->>'label', 'why', 'pass case held by identity: ' || (x->>'out')); end if;
    elsif position(v_oc in x->>'out') <> 1 then
      bad := bad || to_jsonb(replace(x->>'label', 'r340:', '') || ' got ' || left(replace(replace(x->>'out', 'IDENTITY_', 'ID_'), 'UNFENCED_GOVERNED_WRITE', 'WRITE'), 44));
    end if;
  end loop;

  -- the exact set of distinct requested cases, none missing or doubled
  v_expected := array['own_plus_active', 'own_plus_inactive', 'own_plus_unmatched', 'shared_code',
                      'r340:009982F', 'r340:029878G', 'r340:069701A', 'r340:103208E', 'r340:121326E', 'r340:099037B', 'r340:061457F', 'r340:079150M',
                      'r340:092696A', 'r340:078847G', 'r340:076916E', 'r340:096442B', 'r340:022342G', 'r340:023939C', 'r340:019182M', 'r340:074185G',
                      'r340:084691F', 'r340:008426J', 'r340:108337M'];
  v_got := array(select e->>'label' from jsonb_array_elements(v_res) e order by 1);
  if v_got <> array(select unnest(v_expected) order by 1) then
    bad := bad || jsonb_build_object('why', 'case set differs', 'got', to_jsonb(v_got)); end if;

  -- positive control, written under its own fence inside this transaction: the first of 103152E, 117391H, 108360A (chosen read-only on 28 Dec 2026:
  -- each bound page prints only the course's own register code, identity step 1, its newest reading has a 2027 fee read with the active fees
  -- settings version, and no 2027 fee row is held for the course, so a write is a new row; no live row is changed to make room). The release 340 §3 pass cases are bound by name, and the table's own identity gate
  -- (course_fee_identity_gate, the country's tuition policy) writes them unverified with a Layer 4 item: that gate is kept, and their tries are listed.
  for x in select z.e from (select jsonb_build_object('code', v.code) e, v.o from (values ('103152E', 1), ('117391H', 2), ('108360A', 3)) v(code, o) union all
                          select e, 9 from jsonb_array_elements(v_res) e where e->>'label' in ('r340:009982F', 'r340:029878G', 'r340:069701A', 'r340:103208E', 'r340:121326E')
                                                         and e->>'id' ~ '^matched:' and e->>'out' !~ 'IDENTITY_|MAPPING_') z order by z.o, z.e->>'code' loop
    select k.id course_id, g.evidence_id, (select r.job_id from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
              and jsonb_typeof(r.output->'fee') = 'object' order by r.recorded_at desc limit 1) job_id
      into c from catalogue.courses k join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
     where upper(k.course_code) = x->>'code' and k.lifecycle_status = 'active';
    v_f := security.mdg_governed_begin_v1('s2224-stage5-test:' || c.course_id, array[c.course_id], array['fees'], null);
    if not (coalesce(v_f->'claimed', '[]'::jsonb) ? c.course_id::text) then v_ctl := v_ctl || to_jsonb(x->>'code' || ' not claimed'); continue; end if;
    v_out := security.reader_job_admit_fees_v1(c.job_id, v_f || jsonb_build_object('scope_courses', jsonb_build_array(c.course_id)));
    v_ctl := v_ctl || to_jsonb(x->>'code' || ' ' || coalesce((select string_agg(coalesce(w->>'outcome', '?') || coalesce(':' || (w->>'reason'), ''), ',')
                                   from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w where w->>'course_id' = c.course_id::text),
                                  (select 'held:' || string_agg(h->>'reason', ',') from jsonb_array_elements(coalesce(v_out->'page_fee_year_held', '[]'::jsonb)) h
                                    where h->>'course_id' = c.course_id::text), 'none'));
    select (w->>'fee_id')::uuid into v_fee from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w
     where w->>'course_id' = c.course_id::text and w->>'outcome' = 'admitted' and w->>'fee_id' is not null limit 1;
    if v_fee is not null and exists (select 1 from catalogue.course_fees f where f.id = v_fee and f.course_id = c.course_id and f.status = 'active' and f.evidence_id is not null) then
      v_res := v_res || jsonb_build_object('label', 'control', 'code', x->>'code', 'out', 'admitted', 'fee', left(v_fee::text, 8));
      exit;
    end if;
  end loop;
  if not exists (select 1 from jsonb_array_elements(v_res) e where e->>'label' = 'control') then
    bad := bad || jsonb_build_object('why', 'positive control wrote no fee row', 'tries', v_ctl); end if;

  -- part 2 (release 348 §1): the six D74 functions read the setting
  select count(*) into v_n from pg_proc p where p.pronamespace = 'security'::regnamespace
     and p.proname in ('d74_field_candidates_v1', 'd74_intake_candidates_v1', 'admit_field_candidates_v1', 'admit_intake_candidates_v1', 'admit_ready_tick_v1', 'd74_course_monitor_recheck_v1')
     and p.prosrc ~ 'd74\.proof_provider_types' and p.prosrc !~ $$'university_college'$$;
  if v_n <> 6 then bad := bad || jsonb_build_object('why', 'six D74 functions reading the setting: ' || v_n); end if;
  if security.pipeline_list_v1('d74.proof_provider_types', '[]'::jsonb) is distinct from array['university', 'university_college'] then
    bad := bad || jsonb_build_object('why', 'd74.proof_provider_types is not today''s two values'); end if;

  if jsonb_array_length(bad) > 0 then
    raise exception 's2224 stage 5 test FAILED · %', jsonb_build_object('fixtures', v_fix, 'configuration', v_cfg, 'ctl', v_ctl, 'bad', bad, 'cases', (select jsonb_agg(replace(e->>'label', 'r340:', '') || '=' || (e->>'id') || '>' || left(replace(e->>'out', 'IDENTITY_', 'ID_'), 50)) from jsonb_array_elements(v_res) e))::text;
  end if;
  raise exception 'CF-DBTEST-PASSED s2224 stage 5 · %', jsonb_build_object('fixtures', v_fix, 'configuration', v_cfg, 'cases', v_res)::text;
end $t$;
