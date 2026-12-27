-- Guards: CF-247 s2213 AdmitNow-SavingsRefresh (COORD-S1 release 294 §1, §2 and §4, release 296 §1, release 298 §3; release 288 §5). Rolled back.
-- The cases are chosen live inside this transaction (no fixed course): courses with one mapped percentage-off-tuition award (no tiers, not a
-- maximum) at a university with no held fee specimen.
--   (A) a withdrawn fee: the course's only yearly fee goes inactive; in the same statement its saving becomes fee_not_found (yearly_fee_not_live),
--       with no saving and no CRICOS estimate, and the course is published: its search document holds no saving for that award;
--   (B) a replaced fee with one yearly fee: a new active yearly fee (amount + 1000) replaces the old one, which is superseded; the saving is the
--       award's percentage of the new fee, and the search document holds the new saving and not the old one (release 296 §1);
--   (C) a session fee only: no yearly saving and no estimate (not_applicable, fee_basis_not_yearly, the basis named);
--   (D) an award with several rates and none assigned (s2212): no saving (award_not_structured, award_rate_unassigned);
--   (E) an unverified yearly fee only: never used (fee_not_found, yearly_fee_not_live);
--   (F) a course that never had a yearly fee and has no fee of the university's own keeps the Decision 247 estimate;
--   (G) a write that changes nothing the saving reads (a verified date) works nothing out again;
--   (H) the switch savings.refresh_on_fee_change_on at 0: a withdrawal leaves the saving as it was;
--   (I) the service route: a reason is required; more than savings.refresh_batch_max courses are refused; one call gives one receipt.
-- Ends with CF-DBTEST-PASSED and the outcomes. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects created by this file.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  c_a uuid; f_a uuid; m_a uuid; s_a uuid; old_a numeric;
  c_b uuid; f_b uuid; m_b uuid; s_b uuid; old_b numeric; amt_b numeric; pct_b numeric; f_new uuid;
  c_c uuid; c_e uuid; c_f uuid; m_d uuid; c_g uuid; f_g uuid; c_h uuid; f_h uuid;
  r jsonb; fc scholarship.course_financial_calculations; t0 timestamptz; v_out text := ''; n int;
begin
  -- a course with exactly one fee of the university's own (an active yearly one), one mapped award, a calculated saving resting on it
  select b.course_id, b.course_fee_id, b.mapping_id, b.scholarship_id, b.scholarship_saving_amount into c_a, f_a, m_a, s_a, old_a
    from scholarship.course_financial_calculations b
    join catalogue.courses c on c.id = b.course_id
    join scholarship.scholarships s on s.id = b.scholarship_id
    join scholarship.course_mappings m on m.id = b.mapping_id and m.mapping_state = 'mapped'
   where b.calculation_status = 'calculated' and b.fee_basis = 'annual' and s.award_value_type = 'percentage'
     and s.award_applies_to_fee_type = 'tuition_fee' and not coalesce(s.award_value_is_maximum, false)
     and not exists (select 1 from scholarship.award_tiers x where x.scholarship_id = s.id)
     and not exists (select 1 from pipeline.module_golden_pages p where p.provider_id = c.provider_id and p.retired_at is null and p.module = 'fees')
     and (select count(*) from scholarship.course_mappings m2 where m2.course_id = b.course_id and m2.mapping_state = 'mapped') = 1
     and (select count(*) from catalogue.course_fees f where f.course_id = b.course_id and f.audience = 'international' and f.fee_type = 'provider_current_tuition') = 1
     and exists (select 1 from catalogue.course_fees f where f.id = b.course_fee_id and f.status = 'active')
     and not exists (select 1 from pipeline.manual_locks l where l.entity_id::text in (b.course_id::text, b.course_fee_id::text))
   order by b.course_id limit 1;
  select b.course_id, b.course_fee_id, b.mapping_id, b.scholarship_id, b.scholarship_saving_amount, b.award_percentage into c_b, f_b, m_b, s_b, old_b, pct_b
    from scholarship.course_financial_calculations b
    join catalogue.courses c on c.id = b.course_id
    join scholarship.scholarships s on s.id = b.scholarship_id
    join scholarship.course_mappings m on m.id = b.mapping_id and m.mapping_state = 'mapped'
   where b.calculation_status = 'calculated' and b.fee_basis = 'annual' and s.award_value_type = 'percentage'
     and s.award_applies_to_fee_type = 'tuition_fee' and not coalesce(s.award_value_is_maximum, false)
     and not exists (select 1 from scholarship.award_tiers x where x.scholarship_id = s.id)
     and not exists (select 1 from pipeline.module_golden_pages p where p.provider_id = c.provider_id and p.retired_at is null and p.module = 'fees')
     and (select count(*) from scholarship.course_mappings m2 where m2.course_id = b.course_id and m2.mapping_state = 'mapped') = 1
     and (select count(*) from catalogue.course_fees f where f.course_id = b.course_id and f.audience = 'international' and f.fee_type = 'provider_current_tuition') = 1
     and exists (select 1 from catalogue.course_fees f where f.id = b.course_fee_id and f.status = 'active')
     and not exists (select 1 from pipeline.manual_locks l where l.entity_id::text in (b.course_id::text, b.course_fee_id::text))
     and b.course_id <> c_a
   order by b.course_id desc limit 1;
  if c_a is null or c_b is null then raise exception 's2213 fixture: no course with one live yearly fee and one mapped award'; end if;

  -- (A) withdrawn
  t0 := now();
  update catalogue.course_fees set status = 'inactive', valid_to = current_date, updated_at = now() where id = f_a;
  select * into fc from scholarship.course_financial_calculations where mapping_id = m_a;
  if fc.calculation_status <> 'fee_not_found' or fc.metadata->>'reason_code' <> 'yearly_fee_not_live' or fc.scholarship_saving_amount is not null
     or fc.course_fee_id is not null or fc.fee_basis is not null or fc.calculated_at <> t0 then
    raise exception 's2213 (A): % % % %', fc.calculation_status, fc.metadata->>'reason_code', fc.scholarship_saving_amount, fc.fee_basis; end if;
  if coalesce((select d.generated_at from search.course_documents d where d.course_id = c_a) >= t0, false) is false
     or exists (select 1 from search.course_documents d, jsonb_array_elements(coalesce(d.scholarship_options, '[]'::jsonb)) o
                 where d.course_id = c_a and (o->>'saving_per_year')::numeric = old_a) then
    raise exception 's2213 (A): the course was not published without the old saving'; end if;
  v_out := v_out || 'A withdrawn: fee_not_found, no saving, published; ';

  -- (B) replaced by one yearly fee
  select amount + 1000 into amt_b from catalogue.course_fees where id = f_b;
  f_new := gen_random_uuid();
  insert into catalogue.course_fees (id, course_id, fee_year, audience, fee_type, amount, currency_code, basis, load_basis, is_csp, notes, valid_from,
                                     source_id, evidence_id, confidence, campus_id, source_fee_key, status, last_verified_at, updated_at, source_snapshot_at)
  select f_new, course_id, fee_year, audience, fee_type, amt_b, currency_code, basis, load_basis, is_csp, 's2213 test replacement', current_date,
         source_id, evidence_id, confidence, campus_id, coalesce(source_fee_key, '') || ':s2213', 'active', now(), now(), source_snapshot_at
    from catalogue.course_fees where id = f_b;
  update catalogue.course_fees set status = 'superseded', valid_to = current_date, updated_at = now() where id = f_b and status = 'active';
  select * into fc from scholarship.course_financial_calculations where mapping_id = m_b;
  if fc.calculation_status <> 'calculated' or fc.course_fee_id <> f_new or fc.scholarship_saving_amount <> round(amt_b * pct_b / 100.0, 2) then
    raise exception 's2213 (B): % % %', fc.calculation_status, fc.course_fee_id, fc.scholarship_saving_amount; end if;
  if not exists (select 1 from search.course_documents d, jsonb_array_elements(coalesce(d.scholarship_options, '[]'::jsonb)) o
                  where d.course_id = c_b and (o->>'saving_per_year')::numeric = round(amt_b * pct_b / 100.0, 2))
     or exists (select 1 from search.course_documents d, jsonb_array_elements(coalesce(d.scholarship_options, '[]'::jsonb)) o
                 where d.course_id = c_b and (o->>'saving_per_year')::numeric = old_b) then
    raise exception 's2213 (B): the search document does not hold the new saving only'; end if;
  v_out := v_out || 'B replaced: ' || old_b || ' -> ' || fc.scholarship_saving_amount || ' on the search document; ';

  -- (C) a session (or other non-yearly) fee only
  select b.course_id into c_c from scholarship.course_financial_calculations b
    join scholarship.scholarships s on s.id = b.scholarship_id and s.award_value_type = 'percentage' and s.award_applies_to_fee_type = 'tuition_fee'
         and not coalesce(s.award_value_is_maximum, false) and not exists (select 1 from scholarship.award_tiers x where x.scholarship_id = s.id)
   where exists (select 1 from catalogue.course_fees f where f.course_id = b.course_id and f.audience = 'international' and f.fee_type = 'provider_current_tuition'
                   and f.status = 'active' and f.basis = 'session' and f.amount > 0)
     and not exists (select 1 from catalogue.course_fees f where f.course_id = b.course_id and f.audience = 'international' and f.fee_type = 'provider_current_tuition'
                   and f.status = 'active' and f.basis <> 'session')
   order by b.course_id limit 1;
  if c_c is null then raise exception 's2213 fixture: no course with a session fee only'; end if;
  r := security.savings_refresh_courses_v1(array[c_c], true);
  if exists (select 1 from scholarship.course_financial_calculations b join scholarship.scholarships s on s.id = b.scholarship_id
              where b.course_id = c_c and s.award_value_type = 'percentage' and not exists (select 1 from scholarship.award_tiers x where x.scholarship_id = s.id)
                and s.award_applies_to_fee_type = 'tuition_fee' and not coalesce(s.award_value_is_maximum, false)
                and (b.calculation_status <> 'not_applicable' or b.metadata->>'reason_code' <> 'fee_basis_not_yearly'
                     or b.calculation_reason not like '%fee per session, not per year%' or b.scholarship_saving_amount is not null)) then
    raise exception 's2213 (C): %', r; end if;
  v_out := v_out || 'C session only: not_applicable; ';

  -- (D) several rates, none assigned (s2212's rule kept)
  select m.id into m_d from scholarship.course_mappings m
   where m.mapping_state = 'mapped'
     and (select count(*) from scholarship.award_tiers x where x.scholarship_id = m.scholarship_id and (x.percentage is not null or x.amount is not null)) > 1
     and not exists (select 1 from scholarship.course_tier_assignments a where a.mapping_id = m.id)
   order by m.id limit 1;
  if m_d is not null then
    fc := scholarship.refresh_course_financial_calculation(m_d);
    if fc.calculation_status <> 'award_not_structured' or fc.metadata->>'reason_code' <> 'award_rate_unassigned' or fc.scholarship_saving_amount is not null then
      raise exception 's2213 (D): % %', fc.calculation_status, fc.metadata->>'reason_code'; end if;
    v_out := v_out || 'D several rates: award_not_structured; ';
  else v_out := v_out || 'D no such award live; '; end if;

  -- (E) an unverified yearly fee only
  select b.course_id into c_e from scholarship.course_financial_calculations b
    join scholarship.scholarships s on s.id = b.scholarship_id and s.award_value_type = 'percentage' and s.award_applies_to_fee_type = 'tuition_fee'
         and not coalesce(s.award_value_is_maximum, false) and not exists (select 1 from scholarship.award_tiers x where x.scholarship_id = s.id)
   where exists (select 1 from catalogue.course_fees f where f.course_id = b.course_id and f.audience = 'international' and f.fee_type = 'provider_current_tuition'
                   and f.status = 'unverified' and f.basis in ('annual', 'indicative_annual') and f.amount > 0)
     and not exists (select 1 from catalogue.course_fees f where f.course_id = b.course_id and f.audience = 'international' and f.fee_type = 'provider_current_tuition'
                   and f.status = 'active')
   order by b.course_id limit 1;
  if c_e is null then raise exception 's2213 fixture: no course with an unverified yearly fee only'; end if;
  r := security.savings_refresh_courses_v1(array[c_e], false);
  if exists (select 1 from scholarship.course_financial_calculations b join scholarship.scholarships s on s.id = b.scholarship_id
              where b.course_id = c_e and s.award_value_type = 'percentage' and not exists (select 1 from scholarship.award_tiers x where x.scholarship_id = s.id)
                and s.award_applies_to_fee_type = 'tuition_fee' and not coalesce(s.award_value_is_maximum, false)
                and (b.calculation_status <> 'fee_not_found' or b.metadata->>'reason_code' <> 'yearly_fee_not_live' or b.scholarship_saving_amount is not null)) then
    raise exception 's2213 (E): %', r; end if;
  v_out := v_out || 'E unverified only: fee_not_found; ';

  -- (F) never had a yearly fee, no fee of its own: the Decision 247 estimate stays
  select b.course_id into c_f from scholarship.course_financial_calculations b
   where b.calculation_status = 'calculated' and b.fee_basis = 'estimated_annual_from_registered_total'
     and not exists (select 1 from catalogue.course_fees f where f.course_id = b.course_id and f.audience = 'international' and f.fee_type = 'provider_current_tuition')
   order by b.course_id limit 1;
  if c_f is null then raise exception 's2213 fixture: no course on the Decision 247 estimate'; end if;
  r := security.savings_refresh_courses_v1(array[c_f], false);
  if not exists (select 1 from scholarship.course_financial_calculations b where b.course_id = c_f and b.calculation_status = 'calculated'
                  and b.fee_basis = 'estimated_annual_from_registered_total') then raise exception 's2213 (F): the estimate is gone: %', r; end if;
  v_out := v_out || 'F never yearly: estimate kept; ';

  -- (G) a verified date only: nothing is worked out again
  select b.course_id, b.course_fee_id into c_g, f_g from scholarship.course_financial_calculations b
    join catalogue.course_fees f on f.id = b.course_fee_id and f.status = 'active'
    join catalogue.courses c on c.id = b.course_id
   where b.calculation_status = 'calculated' and b.calculated_at < t0 and b.course_id not in (c_a, c_b)
     and not exists (select 1 from pipeline.module_golden_pages p where p.provider_id = c.provider_id and p.retired_at is null and p.module = 'fees')
   order by b.course_id limit 1;
  update catalogue.course_fees set last_verified_at = now() where id = f_g;
  if exists (select 1 from scholarship.course_financial_calculations b where b.course_id = c_g and b.calculated_at = t0) then
    raise exception 's2213 (G): a verified date worked a saving out again'; end if;
  v_out := v_out || 'G verified date: nothing; ';

  -- (H) switch off
  select b.course_id, b.course_fee_id into c_h, f_h from scholarship.course_financial_calculations b
    join catalogue.course_fees f on f.id = b.course_fee_id and f.status = 'active'
    join catalogue.courses c on c.id = b.course_id
   where b.calculation_status = 'calculated' and b.calculated_at < t0 and b.course_id not in (c_a, c_b, c_g)
     and (select count(*) from catalogue.course_fees f2 where f2.course_id = b.course_id and f2.audience = 'international' and f2.fee_type = 'provider_current_tuition') = 1
     and not exists (select 1 from pipeline.module_golden_pages p where p.provider_id = c.provider_id and p.retired_at is null and p.module = 'fees')
     and not exists (select 1 from pipeline.manual_locks l where l.entity_id::text in (b.course_id::text, b.course_fee_id::text))
   order by b.course_id desc limit 1;
  update pipeline.platform_toolset_settings set value = '0'::jsonb where toolset_key = 'pipeline' and key = 'savings.refresh_on_fee_change_on';
  update catalogue.course_fees set status = 'inactive', updated_at = now() where id = f_h;
  if exists (select 1 from scholarship.course_financial_calculations b where b.course_id = c_h and b.calculated_at = t0) then
    raise exception 's2213 (H): the switch at 0 still worked a saving out again'; end if;
  update pipeline.platform_toolset_settings set value = '1'::jsonb where toolset_key = 'pipeline' and key = 'savings.refresh_on_fee_change_on';
  v_out := v_out || 'H switch 0: nothing; ';

  -- (I) the service route
  begin perform security.savings_refresh_v1(array[c_h], ' '); raise exception 's2213 (I): no reason was accepted';
  exception when others then if sqlerrm not like 'INVALID_INPUT: a reason is required%' then raise; end if; end;
  begin perform security.savings_refresh_v1(array(select gen_random_uuid() from generate_series(1, security.pipeline_num_v1('savings.refresh_batch_max', 50)::int + 1)), 's2213 test');
        raise exception 's2213 (I): too many courses were accepted';
  exception when others then if sqlerrm not like 'INVALID_INPUT: at most%' then raise; end if; end;
  select count(*) into n from pipeline.admin_control_events where area = 'scholarships' and action = 'savings_refresh';
  r := security.savings_refresh_v1(array[c_h], 's2213 test: the fee was withdrawn while the switch was off');
  if (r->>'courses')::int <> 1 or (r->>'changed')::int <> 1 or r->>'receipt' is null
     or (select count(*) from pipeline.admin_control_events where area = 'scholarships' and action = 'savings_refresh') <> n + 1
     or not exists (select 1 from scholarship.course_financial_calculations b where b.course_id = c_h and b.calculated_at = t0) then
    raise exception 's2213 (I): %', r; end if;
  v_out := v_out || 'I route: reason and limit refused, one receipt, ' || (r->>'changed') || ' changed; ';

  raise exception 'CF-DBTEST-PASSED s2213: %', v_out;
end $t$;
