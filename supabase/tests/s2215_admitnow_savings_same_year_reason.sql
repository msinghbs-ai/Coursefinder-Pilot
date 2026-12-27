-- Guards: CF-247 s2215 AdmitNow-SavingsRefresh, the same-year reason (COORD-S1 release 303 §2, go in release 304 §2). Rolled back.
-- No live award is in the release 303 §2 shape today (the 1,598 links with a year-stated award and only another year's yearly fee have awards that
-- are not structured percentages off tuition), so the case is made inside this transaction on a live calculated saving: a course with one fee of
-- the university's own (a live yearly fee of a stated year), one mapped percentage-off-tuition award (no tiers, not a maximum), at a university
-- with no held fee specimen and no manual lock; the award is given the next year as its academic year.
--   (A) the release 303 §2 case: fee_not_found, yearly_fee_not_same_year, both years named in the reason, no saving, no fee bound, no estimate,
--       the fee seen recorded; never fee_basis_not_yearly;
--   (B) a live session fee is written beside it (through the fee-change trigger): the same-year reason still, never fee_basis_not_yearly;
--   (C) s2213's basis case is kept: a session (non-yearly) fee only gives not_applicable, fee_basis_not_yearly, the basis named;
--   (D) a live yearly fee of the award's year (or any year, for an award that states none) still gives a calculated saving;
--   (E) through the fee-change trigger: on (A)'s course, a live yearly fee for the award's year is written; in the same statement the saving is
--       the award's percentage of that fee.
-- Ends with CF-DBTEST-PASSED and the outcomes. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects created by this file.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  m_a uuid; c_a uuid; f_a uuid; s_a uuid; y_a int; fy_a int; pct_a numeric; amt_a numeric; f_new uuid; f_ses uuid;
  c_c uuid; m_d uuid;
  r jsonb; fc scholarship.course_financial_calculations; v_out text := '';
begin
  select b.mapping_id, b.course_id, f.id, s.id, f.fee_year, b.award_percentage, f.amount into m_a, c_a, f_a, s_a, fy_a, pct_a, amt_a
    from scholarship.course_financial_calculations b
    join catalogue.courses c on c.id = b.course_id
    join scholarship.scholarships s on s.id = b.scholarship_id
    join scholarship.course_mappings m on m.id = b.mapping_id and m.mapping_state = 'mapped'
    join catalogue.course_fees f on f.id = b.course_fee_id and f.status = 'active' and f.fee_year is not null
   where b.calculation_status = 'calculated' and b.fee_basis = 'annual' and s.award_value_type = 'percentage'
     and s.award_applies_to_fee_type = 'tuition_fee' and not coalesce(s.award_value_is_maximum, false)
     and (s.award_currency_code is null or s.award_currency_code = f.currency_code)
     and not exists (select 1 from scholarship.award_tiers x where x.scholarship_id = s.id)
     and not exists (select 1 from pipeline.module_golden_pages p where p.provider_id = c.provider_id and p.retired_at is null and p.module = 'fees')
     and (select count(*) from scholarship.course_mappings m2 where m2.course_id = b.course_id and m2.mapping_state = 'mapped') = 1
     and (select count(*) from catalogue.course_fees f2 where f2.course_id = b.course_id and f2.audience = 'international' and f2.fee_type = 'provider_current_tuition') = 1
     and not exists (select 1 from pipeline.manual_locks l where l.entity_id::text in (b.course_id::text, f.id::text, s.id::text))
   order by b.course_id limit 1;
  if m_a is null then raise exception 's2215 fixture: no calculated saving on a course with one live yearly fee of a stated year'; end if;
  y_a := fy_a + 1;
  update scholarship.scholarships set academic_year = y_a where id = s_a;

  -- (A) an award for the next year on a course whose only live fee is a yearly fee of the year before
  r := security.savings_refresh_courses_v1(array[c_a], false);
  select * into fc from scholarship.course_financial_calculations where mapping_id = m_a;
  if fc.calculation_status <> 'fee_not_found' or fc.metadata->>'reason_code' <> 'yearly_fee_not_same_year'
     or fc.scholarship_saving_amount is not null or fc.course_fee_id is not null or fc.fee_basis is not null
     or (fc.metadata->>'fee_seen_id')::uuid is distinct from f_a
     or position(y_a::text in fc.calculation_reason) = 0 or position(fy_a::text in fc.calculation_reason) = 0
     or fc.calculation_reason like '%not per year%' then
    raise exception 's2215 (A): % % % %', fc.calculation_status, fc.metadata->>'reason_code', fc.calculation_reason, r; end if;
  v_out := v_out || 'A award ' || y_a || ', fee ' || fy_a || ': fee_not_found, same-year reason; ';

  -- (B) a live session fee written beside it: the same-year reason still
  f_ses := gen_random_uuid();
  insert into catalogue.course_fees (id, course_id, fee_year, audience, fee_type, amount, currency_code, basis, load_basis, is_csp, notes, valid_from,
                                     source_id, evidence_id, confidence, campus_id, source_fee_key, status, last_verified_at, updated_at, source_snapshot_at)
  select f_ses, course_id, fee_year, audience, fee_type, round(amount / 2, 2), currency_code, 'session', load_basis, is_csp, 's2215 test session fee', current_date,
         source_id, evidence_id, confidence, campus_id, coalesce(source_fee_key, '') || ':s2215s', 'active', now(), now(), source_snapshot_at
    from catalogue.course_fees where id = f_a;
  select * into fc from scholarship.course_financial_calculations where mapping_id = m_a;
  if fc.calculation_status <> 'fee_not_found' or fc.metadata->>'reason_code' <> 'yearly_fee_not_same_year' or fc.scholarship_saving_amount is not null then
    raise exception 's2215 (B): % % %', fc.calculation_status, fc.metadata->>'reason_code', fc.calculation_reason; end if;
  v_out := v_out || 'B with a session fee beside it: same-year reason; ';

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
    join scholarship.scholarships s on s.id = b.scholarship_id
    join catalogue.course_fees f on f.id = b.course_fee_id and f.status = 'active' and (s.academic_year is null or f.fee_year = s.academic_year)
    join scholarship.course_mappings m on m.id = b.mapping_id and m.mapping_state = 'mapped'
   where b.calculation_status = 'calculated' and b.fee_basis = 'annual' and b.course_id <> c_a
     and not exists (select 1 from scholarship.award_tiers x where x.scholarship_id = s.id)
     and not exists (select 1 from catalogue.course_fees f2 where f2.course_id = b.course_id and f2.id <> f.id and f2.audience = 'international'
                       and f2.fee_type = 'provider_current_tuition' and coalesce(f2.status, 'active') = 'active' and f2.amount > 0
                       and f2.fee_year is not distinct from f.fee_year and f2.amount <> f.amount)
   order by b.mapping_id limit 1;
  if m_d is null then raise exception 's2215 fixture: no calculated saving on a live yearly fee'; end if;
  fc := scholarship.refresh_course_financial_calculation(m_d);
  if fc.calculation_status <> 'calculated' or fc.scholarship_saving_amount is null then
    raise exception 's2215 (D): % %', fc.calculation_status, fc.calculation_reason; end if;
  v_out := v_out || 'D yearly fee of the award''s year: calculated; ';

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
