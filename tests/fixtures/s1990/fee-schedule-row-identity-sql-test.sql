-- Guards: CF-247 s1990 Engine-FeeScheduleRowIdentity (Platform Admin, approved by name 17 Dec 2026 18:59; COORD-S1 #3446): a fee-list row with a blank
-- CRICOS column binds by its exact unique title; a shared title binds nothing; a registration may list codes for its stated period beside the list's
-- general registration; a semester registration is stored per semester (never annualised). One rolled-back transaction after the migration.
begin;
-- the routes accept the service owner only (live functions are owned by postgres); the fixture database owns them as its own user
alter function security.fee_schedule_register_v2(uuid, text, integer, text, text, text, text, text, text, text[]) owner to postgres;
do $t$
declare p uuid := '0e1532b8-de30-4761-87fe-460684608633'; w text; a uuid; c uuid; d uuid; ka text; kc text; r record; n int; v jsonb; u text;
begin
  select website into w from catalogue.providers where id = p;
  u := rtrim(w, '/') || '/fees/2027-international-fees.pdf';
  select c0.id, upper(btrim(cr.registration_code)) into a, ka from catalogue.courses c0 join catalogue.course_registrations cr on cr.course_id = c0.id
   where c0.provider_id = p and c0.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' order by c0.id limit 1;
  select c0.id, upper(btrim(cr.registration_code)) into c, kc from catalogue.courses c0 join catalogue.course_registrations cr on cr.course_id = c0.id
   where c0.provider_id = p and c0.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' and c0.id <> a order by c0.id limit 1;
  select c0.id into d from catalogue.courses c0 where c0.provider_id = p and c0.lifecycle_status = 'active' and c0.id not in (a, c) order by c0.id limit 1;
  update catalogue.courses set canonical_title = 'Graduate Diploma in Fixture Commerce (Management)' where id = a;
  update catalogue.courses set canonical_title = 'Study Abroad Fixture Shared' where id in (c, d);
  select * into r from security.fee_schedule_bind_v1(p, '', 'Graduate Diploma in Fixture Commerce (Management)');
  if r.course_id = a and r.bound_by = 'exact_title' and r.course_cricos = ka then raise notice 'PASS 1 a row with a blank code binds by its exact unique title'; else raise notice 'FAIL 1 %', r; end if;
  select count(*) into n from security.fee_schedule_bind_v1(p, '', 'Study Abroad Fixture Shared');
  if n = 0 then raise notice 'PASS 2 a title shared by two courses binds nothing'; else raise notice 'FAIL 2'; end if;
  select count(*) into n from security.fee_schedule_bind_v1(p, '', 'Graduate Diploma in Fixture Commerce');
  if n = 0 then raise notice 'PASS 3 a partial title binds nothing'; else raise notice 'FAIL 3'; end if;
  insert into pipeline.fee_schedule_registrations (schedule_key, provider_cricos, url, fee_year, basis, label, fee_period, state, reason)
  select 'fx_general_2027', min(upper(btrim(pr.registration_code))), u, 2027, 'annual', 'Fixture general list', 'year', 'active', 's1990 fixture'
    from catalogue.provider_registrations pr where pr.provider_id = p and lower(pr.registration_scheme) = 'cricos';
  insert into pipeline.fee_schedule_registrations (schedule_key, provider_cricos, url, fee_year, basis, label, fee_period, periods_per_year, state, reason)
  select 'fx_other_basis', min(upper(btrim(pr.registration_code))), u || '?other', 2027, 'indicative_annual', 'Fixture basis row', 'semester', 2, 'held', 's1990 fixture'
    from catalogue.provider_registrations pr where pr.provider_id = p and lower(pr.registration_scheme) = 'cricos';
  v := security.fee_schedule_register_v2(p, u, 2027, 'indicative_annual', 'semester', 'Fixture Table 6, per semester', 's1990 fixture', 'active', null, array[kc]);
  if (v->>'registered')::boolean and v->'codes' = jsonb_build_array(kc)
     and exists (select 1 from pipeline.fee_schedule_registrations x where x.schedule_key = v->>'schedule_key' and x.fee_period = 'semester' and x.codes = array[kc])
     and exists (select 1 from pipeline.fee_schedule_registrations x where x.schedule_key = 'fx_general_2027')
    then raise notice 'PASS 4 a code-scoped semester registration sits beside the general one at the same list and year'; else raise notice 'FAIL 4 %', v; end if;
  v := security.fee_schedule_register_v2(p, u, 2027, 'indicative_annual', 'semester', 'Fixture again', 's1990 fixture', 'active', null, array[kc]);
  if v->>'reason' = 'CODES_ALREADY_REGISTERED' then raise notice 'PASS 5 the same codes cannot be registered twice for one list and year'; else raise notice 'FAIL 5 %', v; end if;
  begin
    v := security.fee_schedule_register_v2(p, u, 2027, 'indicative_annual', 'semester', 'Fixture foreign', 's1990 fixture', 'active', null, array['999999Z']);
    raise notice 'FAIL 6 %', v;
  exception when sqlstate '22023' then raise notice 'PASS 6 a code that is not the university''s is refused';
  end;
  if security.fee_basis_family_v1('semester') = 'semester'
     and pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure) ~ 'v_basis:=case when security\.fee_basis_family_v1\(coalesce\(v_reg\.fee_period'
    then raise notice 'PASS 7 a semester registration stores a semester amount as printed (never annualised)'; else raise notice 'FAIL 7'; end if;
  v := to_jsonb(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure));
  if v #>> '{}' ~ 'not \(coalesce\(cardinality\(reg\.codes\),0\)=0 and x\.course_cricos = any \(scoped\.codes\)\)' and v #>> '{}' ~ 'title_scoped as'
     and v #>> '{}' ~ 'coalesce\(x\.quote,''''\) !~ ''\\m\[0-9\]\{6\}\[0-9A-Z\]\\M'''
    then raise notice 'PASS 8 the general registration leaves listed codes to their registration; title rows carry no CRICOS'; else raise notice 'FAIL 8'; end if;
end $t$;
rollback;
