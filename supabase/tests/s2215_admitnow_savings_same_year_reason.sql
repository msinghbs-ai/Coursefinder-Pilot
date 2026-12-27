-- Guards: CF-247 s2215 AdmitNow-SavingsRefresh, the same-year reason (COORD-S1 release 303 §2, go in release 304 §2). Rolled back.
-- The cases are chosen live inside this transaction (no fixed course): mapped percentage-off-tuition awards (no tiers, not a maximum) that state
-- an academic year, at a university with no held fee specimen and no manual lock on the course or fee.
--   (A) the release 303 §2 case: an award for one year on a course whose only live fee of the university's own is a yearly fee of an earlier
--       year: fee_not_found, yearly_fee_not_same_year, both years named in the reason, no saving, no fee bound, no estimate, the fee seen recorded;
--   (B) a live yearly fee of another year beside a live fee in another basis: the same-year reason still (never fee_basis_not_yearly);
--   (C) s2213's basis case is kept: a session (non-yearly) fee only gives not_applicable, fee_basis_not_yearly, the basis named;
--   (D) a same-year live yearly fee still gives a calculated saving;
--   (E) through the fee-change trigger: on (A)'s course, a live yearly fee for the award's year is written; in the same statement the saving is
--       the award's percentage of that fee.
-- Ends with CF-DBTEST-PASSED and the outcomes. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects created by this file.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  m_a uuid; c_a uuid; f_a uuid; y_a int; fy_a int; pct_a numeric; amt_a numeric; f_new uuid;
  m_b uuid; c_b uuid; c_c uuid; m_d uuid;
  r jsonb; fc scholarship.course_financial_calculations; v_out text := '';
begin
  -- (A) one live fee of the university's own: a yearly fee of an earlier year than the award's
  select m.id, m.course_id, f.id, s.academic_year, f.fee_year, s.award_percentage, f.amount into m_a, c_a, f_a, y_a, fy_a, pct_a, amt_a
    from scholarship.course_mappings m
    join scholarship.scholarships s on s.id = m.scholarship_id
    join catalogue.courses c on c.id = m.course_id
    join catalogue.course_fees f on f.course_id = m.course_id and f.audience = 'international' and f.fee_type = 'provider_current_tuition'
         and f.status = 'active' and f.amount > 0 and f.basis in ('annual', 'indicative_annual', 'current indicative annual international tuition')
   where m.mapping_state = 'mapped' and s.academic_year is not null and f.fee_year is not null and f.fee_year < s.academic_year
     and s.award_value_type = 'percentage' and s.award_percentage is not null and s.award_applies_to_fee_type = 'tuition_fee'
     and not coalesce(s.award_value_is_maximum, false) and (s.award_currency_code is null or s.award_currency_code = f.currency_code)
     and not exists (select 1 from scholarship.award_tiers x where x.scholarship_id = s.id)
     and (select count(*) from catalogue.course_fees f2 where f2.course_id = m.course_id and f2.audience = 'international'
            and f2.fee_type = 'provider_current_tuition' and coalesce(f2.status, 'active') = 'active' and f2.amount > 0) = 1
     and (select count(*) from scholarship.course_mappings m2 where m2.course_id = m.course_id and m2.mapping_state = 'mapped') = 1
     and not exists (select 1 from pipeline.module_golden_pages p where p.provider_id = c.provider_id and p.retired_at is null and p.module = 'fees')
     and not exists (select 1 from pipeline.manual_locks l where l.entity_id::text in (m.course_id::text, f.id::text))
   order by m.id limit 1;
  if m_a is null then raise exception 's2215 fixture: no award for one year on a course with only an earlier yearly fee'; end if;
  r := security.savings_refresh_courses_v1(array[c_a], false);
  select * into fc from scholarship.course_financial_calculations where mapping_id = m_a;
  if fc.calculation_status <> 'fee_not_found' or fc.metadata->>'reason_code' <> 'yearly_fee_not_same_year'
     or fc.scholarship_saving_amount is not null or fc.course_fee_id is not null or fc.fee_basis is not null
     or (fc.metadata->>'fee_seen_id')::uuid is distinct from f_a
     or position(y_a::text in fc.calculation_reason) = 0 or position(fy_a::text in fc.calculation_reason) = 0
     or fc.calculation_reason like '%not per year%' then
    raise exception 's2215 (A): % % % %', fc.calculation_status, fc.metadata->>'reason_code', fc.calculation_reason, r; end if;
  v_out := v_out || 'A award ' || y_a || ', fee ' || fy_a || ': fee_not_found, same-year reason; ';

  -- (B) a live yearly fee of another year and a live fee in another basis: the same-year reason
  select m.id, m.course_id into m_b, c_b
    from scholarship.course_mappings m
    join scholarship.scholarships s on s.id = m.scholarship_id
   where m.mapping_state = 'mapped' and s.academic_year is not null
     and s.award_value_type = 'percentage' and s.award_percentage is not null and s.award_applies_to_fee_type = 'tuition_fee'
     and not coalesce(s.award_value_is_maximum, false) and not exists (select 1 from scholarship.award_tiers x where x.scholarship_id = s.id)
     and exists (select 1 from catalogue.course_fees f where f.course_id = m.course_id and f.audience = 'international' and f.fee_type = 'provider_current_tuition'
                   and coalesce(f.status, 'active') = 'active' and f.amount > 0 and f.fee_year is not null and f.fee_year <> s.academic_year
                   and f.basis in ('annual', 'indicative_annual', 'current indicative annual international tuition'))
     and not exists (select 1 from catalogue.course_fees f where f.course_id = m.course_id and f.audience = 'international' and f.fee_type = 'provider_current_tuition'
                   and coalesce(f.status, 'active') = 'active' and f.amount > 0 and (f.fee_year is null or f.fee_year = s.academic_year)
                   and f.basis in ('annual', 'indicative_annual', 'current indicative annual international tuition'))
     and exists (select 1 from catalogue.course_fees f where f.course_id = m.course_id and f.audience = 'international' and f.fee_type = 'provider_current_tuition'
                   and coalesce(f.status, 'active') = 'active' and f.amount > 0
                   and coalesce(f.basis, '') not in ('annual', 'indicative_annual', 'current indicative annual international tuition'))
   order by m.id limit 1;
  if m_b is not null then
    fc := scholarship.refresh_course_financial_calculation(m_b);
    if fc.calculation_status <> 'fee_not_found' or fc.metadata->>'reason_code' <> 'yearly_fee_not_same_year' or fc.scholarship_saving_amount is not null then
      raise exception 's2215 (B): % % %', fc.calculation_status, fc.metadata->>'reason_code', fc.calculation_reason; end if;
    v_out := v_out || 'B other year beside another basis: same-year reason; ';
  else v_out := v_out || 'B no such course live; '; end if;

  -- (C) s2213's basis case kept: a session fee only
  select b.course_id into c_c from scholarship.course_financial_calculations b
    join scholarship.scholarships s on s.id = b.scholarship_id and s.award_value_type = 'percentage' and s.award_applies_to_fee_type = 'tuition_fee'
         and not coalesce(s.award_value_is_maximum, false) and not exists (select 1 from scholarship.award_tiers x where x.scholarship_id = s.id)
   where exists (select 1 from catalogue.course_fees f where f.course_id = b.course_id and f.audience = 'international' and f.fee_type = 'provider_current_tuition'
                   and f.status = 'active' and f.basis = 'session' and f.amount > 0)
     and not exists (select 1 from catalogue.course_fees f where f.course_id = b.course_id and f.audience = 'international' and f.fee_type = 'provider_current_tuition'
                   and f.status = 'active' and f.basis <> 'session')
   order by b.course_id limit 1;
  if c_c is null then raise exception 's2215 fixture: no course with a session fee only'; end if;
  r := security.savings_refresh_courses_v1(array[c_c], false);
  if exists (select 1 from scholarship.course_financial_calculations b join scholarship.scholarships s on s.id = b.scholarship_id
              where b.course_id = c_c and s.award_value_type = 'percentage' and not exists (select 1 from scholarship.award_tiers x where x.scholarship_id = s.id)
                and s.award_applies_to_fee_type = 'tuition_fee' and not coalesce(s.award_value_is_maximum, false)
                and (b.calculation_status <> 'not_applicable' or b.metadata->>'reason_code' <> 'fee_basis_not_yearly'
                     or b.calculation_reason not like '%fee per session, not per year%' or b.scholarship_saving_amount is not null)) then
    raise exception 's2215 (C): %', r; end if;
  v_out := v_out || 'C session only: not_applicable kept; ';

  -- (D) a same-year live yearly fee still calculates
  select b.mapping_id into m_d from scholarship.course_financial_calculations b
    join scholarship.scholarships s on s.id = b.scholarship_id and s.academic_year is not null
    join catalogue.course_fees f on f.id = b.course_fee_id and f.status = 'active' and f.fee_year = s.academic_year
    join scholarship.course_mappings m on m.id = b.mapping_id and m.mapping_state = 'mapped'
   where b.calculation_status = 'calculated' and b.fee_basis = 'annual'
     and not exists (select 1 from scholarship.award_tiers x where x.scholarship_id = s.id)
     and not exists (select 1 from catalogue.course_fees f2 where f2.course_id = b.course_id and f2.id <> f.id and f2.audience = 'international'
                       and f2.fee_type = 'provider_current_tuition' and coalesce(f2.status, 'active') = 'active' and f2.amount > 0
                       and f2.fee_year is not distinct from f.fee_year and f2.amount <> f.amount)
   order by b.mapping_id limit 1;
  if m_d is null then raise exception 's2215 fixture: no calculated same-year saving'; end if;
  fc := scholarship.refresh_course_financial_calculation(m_d);
  if fc.calculation_status <> 'calculated' or fc.scholarship_saving_amount is null then
    raise exception 's2215 (D): % %', fc.calculation_status, fc.calculation_reason; end if;
  v_out := v_out || 'D same year: calculated; ';

  -- (E) the trigger: a live yearly fee for the award's year is written on (A)'s course; the saving follows in the same statement
  f_new := gen_random_uuid();
  insert into catalogue.course_fees (id, course_id, fee_year, audience, fee_type, amount, currency_code, basis, load_basis, is_csp, notes, valid_from,
                                     source_id, evidence_id, confidence, campus_id, source_fee_key, status, last_verified_at, updated_at, source_snapshot_at)
  select f_new, course_id, y_a, audience, fee_type, amount + 1000, currency_code, basis, load_basis, is_csp, 's2215 test same-year fee', current_date,
         source_id, evidence_id, confidence, campus_id, coalesce(source_fee_key, '') || ':s2215', 'active', now(), now(), source_snapshot_at
    from catalogue.course_fees where id = f_a;
  select * into fc from scholarship.course_financial_calculations where mapping_id = m_a;
  if fc.calculation_status <> 'calculated' or fc.course_fee_id <> f_new or fc.fee_year <> y_a
     or fc.scholarship_saving_amount <> round((amt_a + 1000) * pct_a / 100.0, 2) then
    raise exception 's2215 (E): % % % %', fc.calculation_status, fc.course_fee_id, fc.fee_year, fc.scholarship_saving_amount; end if;
  v_out := v_out || 'E same-year fee written: calculated ' || fc.scholarship_saving_amount || ' in the same statement; ';

  raise exception 'CF-DBTEST-PASSED s2215: %', v_out;
end $t$;
