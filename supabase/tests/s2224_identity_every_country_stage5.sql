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
-- Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  c record; v_out jsonb; v_res jsonb := '[]'::jsonb; bad jsonb := '[]'::jsonb; x jsonb; o record; v_oc text; v_f jsonb; v_fee uuid; v_n int;
  v_expected text[]; v_got text[];
begin
  -- the signed cases chosen from what the pages print (the newest fee reading on each active course's bound page)
  for c in
    with rd as materialized (
      select g.course_id, g.evidence_id, k.provider_id, upper(k.course_code) code, ri.job_id, ri.output
        from pipeline.coverage_course_pages g join catalogue.courses k on k.id = g.course_id and k.lifecycle_status = 'active'
        cross join lateral (select r.job_id, r.output from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
                             and jsonb_typeof(r.output->'fee') = 'object' order by r.recorded_at desc limit 1) ri
       where g.status = 'bound' and g.evidence_id is not null and jsonb_typeof(ri.output->'cricos_codes') = 'array'),
    pr as (select rd.*, upper(btrim(p)) pc from rd cross join lateral jsonb_array_elements_text(rd.output->'cricos_codes') p
            where exists (select 1 from jsonb_array_elements_text(rd.output->'cricos_codes') q where upper(btrim(q)) = rd.code)),
    cl as (select pr.*,
             case when pr.pc = pr.code then 'own'
                  when exists (select 1 from catalogue.course_registrations cr join catalogue.courses k2 on k2.id = cr.course_id
                                where k2.provider_id = pr.provider_id and upper(btrim(cr.registration_code)) = pr.pc and cr.course_id <> pr.course_id
                                  and cr.status = 'active' and k2.lifecycle_status = 'active') then 'other_active'
                  when not exists (select 1 from catalogue.course_registrations cr join catalogue.courses k2 on k2.id = cr.course_id
                                    where k2.provider_id = pr.provider_id and upper(btrim(cr.registration_code)) = pr.pc) then 'unmatched' end cls
             from pr),
    oa as (select distinct on (course_id) * from cl where cls = 'other_active'
            and not exists (select 1 from cl c2 where c2.course_id = cl.course_id and c2.cls is distinct from 'own' and c2.cls is distinct from 'other_active') order by course_id, code),
    um as (select distinct on (course_id) * from cl where cls = 'unmatched'
            and not exists (select 1 from cl c2 where c2.course_id = cl.course_id and c2.cls is distinct from 'own' and c2.cls is distinct from 'unmatched') order by course_id, code)
    select 'own_plus_active' label, (select code from oa order by code limit 1) code union all
    select 'own_plus_inactive', (select code from oa order by code offset 1 limit 1) union all
    select 'own_plus_unmatched', (select code from um order by code limit 1)
  loop
    v_res := v_res || jsonb_build_object('label', c.label, 'code', c.code);
  end loop;
  -- the shared code page: prints only the course's own code, the course has no own-code identifier, and no title, level-1 heading or breadcrumb
  -- item of the page's signed page text is the course's exact name
  v_res := v_res || jsonb_build_object('label', 'shared_code', 'code', (
    select upper(k.course_code)
      from pipeline.coverage_course_pages g join catalogue.courses k on k.id = g.course_id and k.lifecycle_status = 'active'
      join pipeline.evidence_artifacts e on e.id = g.evidence_id
      join lateral (select r.output from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
                     and jsonb_typeof(r.output->'fee') = 'object' order by r.recorded_at desc limit 1) ri on true
      join lateral (select r.output from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok'
                     and r.evidence_sha256 = e.content_hash order by r.recorded_at desc limit 1) pt on true
     where g.status = 'bound' and upper(btrim(ri.output->>'cricos')) = upper(k.course_code)
       and coalesce(jsonb_array_length(case when jsonb_typeof(ri.output->'cricos_codes') = 'array' then ri.output->'cricos_codes' end), 1) = 1
       and exists (select 1 from catalogue.course_registrations cr where cr.course_id = k.id and cr.status = 'active' and upper(btrim(cr.registration_code)) = upper(k.course_code))
       and not exists (select 1 from catalogue.course_identifiers ci where ci.course_id = k.id)
       and not exists (select 1 from (select pt.output->>'title' t union all select split_part(pt.output->>'title', ' | ', 1)
                                      union all select h->>'text' from jsonb_array_elements(case when jsonb_typeof(pt.output->'headings') = 'array' then pt.output->'headings' else '[]'::jsonb end) h) z
                        where security.course_identity_title_key_v1(z.t) = security.course_identity_title_key_v1(k.canonical_title))
       and not exists (select 1 from jsonb_path_query(coalesce(pt.output->'json_ld', 'null'::jsonb), 'lax $.** ? (@."@type" == "BreadcrumbList")') b)
       and exists (select 1 from catalogue.courses k2 where k2.provider_id = k.provider_id and k2.lifecycle_status = 'active' and k2.id <> k.id)
     order by k.course_code limit 1));

  -- fixtures (inside this transaction only)
  -- own plus an inactive code: the other courses' registrations of the extra codes made inactive
  update catalogue.course_registrations cr set status = 'inactive'
   where cr.status = 'active' and cr.course_id <> (select k.id from catalogue.courses k where upper(k.course_code) = (select e->>'code' from jsonb_array_elements(v_res) e where e->>'label' = 'own_plus_inactive') and k.lifecycle_status = 'active')
     and upper(btrim(cr.registration_code)) in (
       select upper(btrim(p)) from catalogue.courses k
         join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
         cross join lateral (select r.output from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
                              and jsonb_typeof(r.output->'fee') = 'object' order by r.recorded_at desc limit 1) ri
         cross join lateral jsonb_array_elements_text(ri.output->'cricos_codes') p
        where upper(k.course_code) = (select e->>'code' from jsonb_array_elements(v_res) e where e->>'label' = 'own_plus_inactive') and k.lifecycle_status = 'active'
          and upper(btrim(p)) <> upper(k.course_code))
     and exists (select 1 from catalogue.courses k2 where k2.id = cr.course_id and k2.provider_id =
                   (select k.provider_id from catalogue.courses k where upper(k.course_code) = (select e->>'code' from jsonb_array_elements(v_res) e where e->>'label' = 'own_plus_inactive') and k.lifecycle_status = 'active'));
  -- a shared code: the course's own registration also on a second active course of the same university
  insert into catalogue.course_registrations (course_id, scheme, registration_code, country_id, status)
  select (select k2.id from catalogue.courses k2 where k2.provider_id = k.provider_id and k2.lifecycle_status = 'active' and k2.id <> k.id order by k2.course_code limit 1),
         cr.scheme, cr.registration_code, cr.country_id, 'active'
    from catalogue.courses k join catalogue.course_registrations cr on cr.course_id = k.id and cr.status = 'active' and upper(btrim(cr.registration_code)) = upper(k.course_code)
   where upper(k.course_code) = (select e->>'code' from jsonb_array_elements(v_res) e where e->>'label' = 'shared_code') and k.lifecycle_status = 'active'
   limit 1;

  -- the release 340 §3 cases and their named outcome (346 §1: Sunshine Coast 099037B held at the band)
  v_res := v_res || (select jsonb_agg(jsonb_build_object('label', 'r340:' || v.code, 'code', v.code)) from (values
    ('009982F'),('029878G'),('069701A'),('103208E'),('121326E'),('099037B'),('061457F'),('079150M'),('092696A'),('078847G'),('076916E'),
    ('096442B'),('022342G'),('023939C'),('019182M'),('074185G'),('084691F'),('008426J'),('108337M')) v(code));

  -- run each case through the writer (no fence: a case that reaches the write stops at the write fence, which this test reads as "reaches the write")
  for x in select * from jsonb_array_elements(v_res) loop
    select k.id course_id, k.provider_id, g.evidence_id,
           (select r.job_id from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
              and jsonb_typeof(r.output->'fee') = 'object' order by r.recorded_at desc limit 1) job_id,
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
      bad := bad || jsonb_build_object('c', x->>'label', 'why', 'expected ' || v_oc || ', got ' || (x->>'out'));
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

  -- positive control: the first pass case that identity matches, written under its own fence inside this transaction
  for x in select * from jsonb_array_elements(v_res) e where e->>'label' in ('r340:009982F', 'r340:029878G', 'r340:069701A', 'r340:103208E', 'r340:121326E')
                                                         and e->>'id' ~ '^matched:' and e->>'out' !~ 'IDENTITY_|MAPPING_' order by e->>'label' loop
    select k.id course_id, g.evidence_id, (select r.job_id from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok'
              and jsonb_typeof(r.output->'fee') = 'object' order by r.recorded_at desc limit 1) job_id
      into c from catalogue.courses k join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
     where upper(k.course_code) = x->>'code' and k.lifecycle_status = 'active';
    v_f := security.mdg_governed_begin_v1('s2224-stage5-test:' || c.course_id, array[c.course_id], array['fees'], null);
    if not (coalesce(v_f->'claimed', '[]'::jsonb) ? c.course_id::text) then continue; end if;
    v_out := security.reader_job_admit_fees_v1(c.job_id, v_f || jsonb_build_object('scope_courses', jsonb_build_array(c.course_id)));
    -- a value already live comes back unchanged: make that row inactive (inside this transaction) and write it again
    select (w->>'fee_id')::uuid into v_fee from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w
     where w->>'course_id' = c.course_id::text and w->>'outcome' = 'unchanged' and w->>'fee_id' is not null limit 1;
    if v_fee is not null then
      update catalogue.course_fees set status = 'inactive' where id = v_fee;
      v_out := security.reader_job_admit_fees_v1(c.job_id, v_f || jsonb_build_object('scope_courses', jsonb_build_array(c.course_id)));
    end if;
    select (w->>'fee_id')::uuid into v_fee from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) w
     where w->>'course_id' = c.course_id::text and w->>'outcome' = 'admitted' and w->>'fee_id' is not null limit 1;
    if v_fee is not null and exists (select 1 from catalogue.course_fees f where f.id = v_fee and f.course_id = c.course_id and f.status = 'active' and f.evidence_id is not null) then
      v_res := v_res || jsonb_build_object('label', 'control', 'code', x->>'code', 'out', 'admitted', 'fee', left(v_fee::text, 8));
      exit;
    end if;
  end loop;
  if not exists (select 1 from jsonb_array_elements(v_res) e where e->>'label' = 'control') then
    bad := bad || jsonb_build_object('why', 'positive control wrote no fee row'); end if;

  -- part 2 (release 348 §1): the six D74 functions read the setting
  select count(*) into v_n from pg_proc p where p.pronamespace = 'security'::regnamespace
     and p.proname in ('d74_field_candidates_v1', 'd74_intake_candidates_v1', 'admit_field_candidates_v1', 'admit_intake_candidates_v1', 'admit_ready_tick_v1', 'd74_course_monitor_recheck_v1')
     and p.prosrc ~ 'd74\.proof_provider_types' and p.prosrc !~ $$'university_college'$$;
  if v_n <> 6 then bad := bad || jsonb_build_object('why', 'six D74 functions reading the setting: ' || v_n); end if;
  if security.pipeline_list_v1('d74.proof_provider_types', '[]'::jsonb) is distinct from array['university', 'university_college'] then
    bad := bad || jsonb_build_object('why', 'd74.proof_provider_types is not today''s two values'); end if;

  if jsonb_array_length(bad) > 0 then
    raise exception 's2224 stage 5 test FAILED · %', jsonb_build_object('bad', bad, 'cases', (select jsonb_agg(e - 'label' || jsonb_build_object('c', e->>'label')) from jsonb_array_elements(v_res) e))::text;
  end if;
  raise exception 'CF-DBTEST-PASSED s2224 stage 5 · %', jsonb_build_object('cases', v_res)::text;
end $t$;
