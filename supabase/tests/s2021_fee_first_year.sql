-- CF-247 s2021 Engine-FeeScheduleFirstYearPeriod: the verified apply holds a first-year list until the effective fees.period_patterns prove the heading
do $test$
declare v jsonb; yc text := E'2027 Admission Guide FOR INTERNATIONAL STUDENTS\n2027 indicative Year 1 tuition fee (SAUD)/1.0 EFTSL';
  syd uuid := '68022bdf-43e8-44b3-ac14-e9eed9f71e83'; ok boolean;
begin
  -- the pair is set together or not at all
  begin perform security.fee_schedule_registration_period_set_v1('usyd_intl_ug_admission_guide_2027', 'annual', 'first_year', 'test: an unpaired period');
        raise exception 's2021: an unpaired period was accepted';
  exception when sqlstate '22023' then null; end;
  perform security.fee_schedule_registration_period_set_v1('usyd_intl_ug_admission_guide_2027', 'first_year', 'first_year', 'test: first-year list');
  if (select security.fee_schedule_period_v1(r) from pipeline.fee_schedule_registrations r where r.schedule_key = 'usyd_intl_ug_admission_guide_2027') is distinct from 'first_year'
     or (public.svc_fee_schedule_registrations_v2(false)->'usyd_intl_ug_admission_guide_2027'->>'fee_period') is distinct from 'first_year' then
    raise exception 's2021: the effective period is not first_year';
  end if;
  -- no first_year period pattern configured: held, nothing written
  perform security.reader_rule_set_v1('provider', syd, 'fees', 'period_patterns', '["semester=per[[:space:]]+semester"]'::jsonb, 'test: no first-year entry');
  v := public.svc_fee_schedule_apply_verified_v1('00026A', 2027, 'usyd_intl_ug_admission_guide_2027', '424c2da9-48eb-4d7d-b2eb-04a73da74808',
         'bb850ce1acc52800c2ee250233eb48ec58c8e1719c85c2d7373824c8eec198d1', yc, '[]'::jsonb);
  if v->>'reason' is distinct from 'FIRST_YEAR_PERIOD_UNPROVED' then raise exception 's2021: expected FIRST_YEAR_PERIOD_UNPROVED, got %', v; end if;
  -- the configured pattern proves the heading: the apply passes the period check and stops at the next existing gate (no qualification for this list)
  perform security.reader_rule_set_v1('provider', syd, 'fees', 'period_patterns', '["first_year=indicative[[:space:]]+year[[:space:]]+1[[:space:]]+tuition"]'::jsonb, 'test: first-year entry');
  v := public.svc_fee_schedule_apply_verified_v1('00026A', 2027, 'usyd_intl_ug_admission_guide_2027', '424c2da9-48eb-4d7d-b2eb-04a73da74808',
         'bb850ce1acc52800c2ee250233eb48ec58c8e1719c85c2d7373824c8eec198d1', yc, '[]'::jsonb);
  if v->>'reason' = 'FIRST_YEAR_PERIOD_UNPROVED' or coalesce((v->>'applied')::int, 0) <> 0 then raise exception 's2021: the configured pattern did not prove the heading or wrote: %', v; end if;
  -- the annual family is unchanged
  if security.fee_basis_family_v1('first_year') <> 'first_year' or security.fee_basis_family_v1('year') <> 'annual' then raise exception 's2021: families changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2021 %', v;
end $test$;
