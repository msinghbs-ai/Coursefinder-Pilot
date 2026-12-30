-- Guards: CF-247 s2345 Savings-YearInForce (COORD-S1 release 533 section 2). Run after its own migration, then rolled back. The course, its award and its fee are picked at run time; next year's fee is
-- written by the live writer inside the transaction.
--   (0) before next year's fee: v3 gives every saving as stored; the same for a sample of award pages, byte for byte with v2 on every key v2 gives for a linked course;
--   (1) with next year's fee beside this year's: the stored saving and v2 follow the newest fee; Website v3, Zoho v3 and the award's own page (plain and paged) show the saving on the fee v3 shows;
--   (2) two amounts for the year in force: no saving is shown; an award that names a year of its own keeps its stored saving;
--   (3) next year's fee alone: the stored saving stands beside the only fee there is.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  c record; f0 catalogue.course_fees; k scholarship.course_financial_calculations; ev uuid; r jsonb; v jsonb; z jsonb; v2 jsonb; v_award text; v_sav numeric; v_say text[] := '{}'; n int; m int; v_p jsonb; x record;
begin
  -- a course with one live yearly fee of its year in force and a published award whose percentage saving v3 shows today
  select q.id, q.stable_key, q.mapping_id, q.key award, q.saving into c from (
    select k0.id, k0.stable_key, f.mapping_id, s.stable_key as key, f.scholarship_saving_amount saving from scholarship.course_financial_calculations f join scholarship.scholarships s on s.id = f.scholarship_id and s.lifecycle_status = 'active' and s.publication_status = 'published' and s.academic_year is null
      join catalogue.courses k0 on k0.id = f.course_id and k0.lifecycle_status = 'active' join catalogue.course_fees e on e.id = f.course_fee_id and e.status = 'active' and e.basis = 'annual' and e.currency_code = 'AUD'
      join catalogue.course_registrations cr on cr.course_id = k0.id and lower(cr.scheme) = 'cricos'
     where f.calculation_status = 'calculated' and f.fee_type = 'provider_current_tuition' and f.fee_year = security.course_year_in_force_v1(k0.id) and f.award_percentage < 100
       and (select count(*) from catalogue.course_fees y where y.course_id = k0.id and y.status = 'active' and y.fee_type = 'provider_current_tuition') = 1 order by md5(k0.id::text) limit 40) q
   where exists (select 1 from jsonb_array_elements(coalesce(public.website_v3_course(q.stable_key) #> '{item,scholarships}', '[]'::jsonb)) a where a->>'scholarship_id' = q.key and (a->>'saving_per_year')::numeric = q.saving) limit 1;
  if c.id is null then raise exception 's2345 setup: no course with a shown saving'; end if;
  select y.* into strict f0 from catalogue.course_fees y where y.course_id = c.id and y.status = 'active' and y.fee_type = 'provider_current_tuition'; v_award := c.award; v_sav := c.saving;

  -- (0)
  v := public.website_v3_course(c.stable_key)->'item'; v2 := public.website_v2_course(c.stable_key)->'item';
  if v->'scholarships' is distinct from v2->'scholarships' then raise exception '(0) the awards of the course changed: % / %', left((v->'scholarships')::text, 500), left((v2->'scholarships')::text, 500); end if;
  select count(*), count(*) filter (where a.v3 is distinct from a.v2) into n, m from (select public.website_v3_scholarship(s.stable_key) #> '{item,linked_courses}' v3, public.website_v2_scholarship(s.stable_key) #> '{item,linked_courses}' v2
     from (select s0.stable_key from scholarship.scholarships s0 where s0.lifecycle_status = 'active' and s0.publication_status = 'published' and exists (select 1 from scholarship.course_financial_calculations f where f.scholarship_id = s0.id and f.calculation_status = 'calculated'
             and not exists (select 1 from scholarship.course_financial_calculations f2 where f2.scholarship_id = s0.id and f2.calculation_status = 'calculated' and f2.fee_year > security.course_year_in_force_v1(f2.course_id))) order by md5(s0.stable_key) limit 12) s) a;
  if n < 5 or m > 0 then raise exception '(0) % of % award pages changed', m, n; end if;
  v_say := v_say || format('(0) %s awards of the course and %s award pages as stored', jsonb_array_length(v->'scholarships'), n);

  -- (1)
  update pipeline.platform_toolset_settings set value = to_jsonb(2) where toolset_key = 'pipeline' and key = 'gates.fee_year_ahead';
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(e, jsonb_build_object('id', gen_random_uuid(), 'content_hash', encode(extensions.digest('s2345 next', 'sha256'), 'hex'), 'captured_at', now(), 'created_at', now(), 'evidence_group_key', null, 'capture_version', null))).*
    from pipeline.evidence_artifacts e where e.id = f0.evidence_id returning id into ev;
  insert into catalogue.course_fees select (jsonb_populate_record(f0, jsonb_build_object('id', gen_random_uuid(), 'fee_year', f0.fee_year + 1, 'amount', f0.amount + 1000, 'evidence_id', ev, 'source_fee_key', 's2345:' || (f0.fee_year + 1)))).*;
  perform security.savings_refresh_courses_v1(array[c.id], true);
  select f.* into strict k from scholarship.course_financial_calculations f where f.mapping_id = c.mapping_id;
  if k.fee_year <> f0.fee_year + 1 or k.scholarship_saving_amount = v_sav then raise exception '(1) setup: the stored saving did not move to the next fee: %', to_jsonb(k); end if;
  v := public.website_v3_course(c.stable_key)->'item'; z := public.zoho_v3_course(c.stable_key)->'item'; v2 := public.website_v2_course(c.stable_key)->'item';
  if (v #>> '{tuition,year}')::int <> f0.fee_year then raise exception '(1) setup: v3 shows the fee of %', v #>> '{tuition,year}'; end if;
  select a into v_p from jsonb_array_elements(v->'scholarships') a where a->>'scholarship_id' = v_award;
  if (v_p->>'saving_per_year')::numeric <> v_sav or v_p->>'saving_currency' <> 'AUD' then raise exception '(1) Website v3: %', v_p; end if;
  if (select (a->>'saving_per_year')::numeric from jsonb_array_elements(v2->'scholarships') a where a->>'scholarship_id' = v_award) is distinct from k.scholarship_saving_amount then raise exception '(1) v2 does not follow the stored saving'; end if;
  if (select (a->>'saving_per_year')::numeric from jsonb_array_elements(z->'scholarships') a where a->>'scholarship_id' = v_award) is distinct from v_sav then raise exception '(1) Zoho v3: %', left((z->'scholarships')::text, 500); end if;
  if (select jsonb_agg(a - 'saving_per_year' - 'saving_currency' order by n0) from jsonb_array_elements(v->'scholarships') with ordinality q(a, n0)) is distinct from (select jsonb_agg(a - 'saving_per_year' - 'saving_currency' order by n0) from jsonb_array_elements(v2->'scholarships') with ordinality q(a, n0)) then
    raise exception '(1) more than the saving changed'; end if;
  select a into v_p from generate_series(1, 25) g(p) cross join lateral jsonb_array_elements(public.website_v3_scholarship(v_award, jsonb_build_object('page', g.p, 'page_size', 200)) #> '{item,linked_courses}') a where a->>'course_id' = c.stable_key limit 1;
  if (v_p->>'saving_per_year')::numeric is distinct from v_sav or v_p->>'saving_basis' <> 'annual' then raise exception '(1) the award page, paged: %', v_p; end if;
  if (select (a->>'saving_per_year')::numeric from jsonb_array_elements(public.website_v3_scholarship(v_award) #> '{item,linked_courses}') a where a->>'course_id' = c.stable_key) <> v_sav then raise exception '(1) the award page, plain'; end if;
  v_say := v_say || format('(1) fee %s beside %s: v3 and Zoho v3 show %s, the award page too, v2 shows %s', f0.fee_year + 1, f0.fee_year, v_sav, k.scholarship_saving_amount);

  -- (2)
  begin
    insert into catalogue.course_fees select (jsonb_populate_record(f0, jsonb_build_object('id', gen_random_uuid(), 'amount', f0.amount + 1, 'source_fee_key', 's2345:second'))).*;
    select * into x from security.scholarship_saving_in_force_v1(k.scholarship_id, c.id, f0.fee_year);
    if not found or x.saving is not null or x.currency is not null then raise exception '(2) two amounts for one year: %', to_jsonb(x); end if;
    raise exception 's2345 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  begin
    update scholarship.course_financial_calculations set metadata = metadata || jsonb_build_object('academic_year', f0.fee_year + 1) where id = k.id;
    perform 1 from security.scholarship_saving_in_force_v1(k.scholarship_id, c.id, f0.fee_year);
    if found then raise exception '(2) an award of its own year lost its saving'; end if;
    raise exception 's2345 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  -- (3)
  begin
    update catalogue.course_fees set status = 'superseded' where id = f0.id;
    perform 1 from security.scholarship_saving_in_force_v1(k.scholarship_id, c.id, f0.fee_year);
    if found then raise exception '(3) the only fee is next year''s and the saving moved'; end if;
    raise exception 's2345 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  v_say := v_say || '(2) two amounts: no saving; an award of its own year: as stored; (3) next year''s fee alone: as stored'::text;
  raise exception 'CF-DBTEST-PASSED s2345: % (%)', array_to_string(v_say, ' | '), c.stable_key;
end $t$;
