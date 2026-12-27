-- CF-247 s2215 AdmitNow-SavingsRefresh: the same-year reason (COORD-S1 release 303 §2, go in release 304 §2; inside the approved name
-- AdmitNow-SavingsRefresh, s2213). Generic engine; no university, scholarship, course, address, rate, amount or year in this file.
-- s2213's calculation looked for "a live tuition fee in another basis" with no basis filter, so an award for one year on a course whose only live
-- yearly fee is for another year answered fee_basis_not_yearly ("states this course's fee per annual, not per year"). When this was written no
-- saving gave that wrong reason: 1,598 mapped links have a year-stated award and only another year's live yearly fee, but none of those awards is a
-- structured percentage off tuition, so none reaches the fee step. The first that does now gets the right reason:
--   * a live yearly fee of another year: fee_not_found, reason code yearly_fee_not_same_year, both years named, no saving and no estimate
--     (the course had a yearly fee, so Decision 247's estimate does not apply);
--   * only a basis outside the yearly family (session, semester, first year, whole course) counts as another basis: fee_basis_not_yearly as before;
--   * every other branch, and the trigger, the service route and the publish, are unchanged (the body is s2213's byte for byte apart from the
--     block marked s2215, where the two fee look-ups are and the basis branch becomes an elsif).
-- No setting, table, column, constraint, trigger or job added. G3 untouched. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Existing rows are not recalculated by this file: each is worked out again by the next fee write on its course or by security.savings_refresh_v1.
-- Replaces: scholarship.refresh_course_financial_calculation body (s2213, functiondef md5 24767740, prosrc md5 68cd079a; same signature)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2215-admitnow-savings-same-year-reason-contract.spec.mjs; rolled-back database test supabase/tests/s2215_admitnow_savings_same_year_reason.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definition

do $pre$
begin
  if md5(pg_get_functiondef('scholarship.refresh_course_financial_calculation(uuid)'::regprocedure)) <> '247677409e0ebc3e4ee6b696717e92be' then
    raise exception 's2215 pre-check: the live savings calculation is not the s2213 body this replaces'; end if;
end $pre$;

-- the calculation: a live yearly fee of another year gives the same-year reason; only a non-yearly basis gives the basis reason
CREATE OR REPLACE FUNCTION scholarship.refresh_course_financial_calculation(p_mapping_id uuid)
 RETURNS scholarship.course_financial_calculations
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'scholarship', 'catalogue', 'pipeline'
AS $function$
declare
  v_map scholarship.course_mappings%rowtype;
  v_s scholarship.scholarships%rowtype;
  v_fee catalogue.course_fees%rowtype;
  v_other catalogue.course_fees%rowtype;  -- s2213: a live tuition fee of the university's own in another basis
  v_status text;
  v_reason text;
  v_code text;  -- s2213: reason code, kept in the row's metadata
  v_saving numeric(14,2);
  v_net numeric(14,2);
  v_formula text;
  v_result scholarship.course_financial_calculations%rowtype;
  v_years numeric;
  v_est numeric(14,2); v_pct numeric; v_tier scholarship.award_tiers%rowtype;  -- s1322
begin
  if current_user not in ('service_role','postgres') then
    raise exception 'service_role required' using errcode='42501';
  end if;
  select * into v_map from scholarship.course_mappings where id=p_mapping_id;
  if not found then raise exception 'mapping not found' using errcode='22023'; end if;
  select * into v_s from scholarship.scholarships where id=v_map.scholarship_id;
  -- s1322 (27 Nov 2026): a course assigned a tier of the scholarship's own table takes that tier's exact percentage
  select t.* into v_tier from scholarship.course_tier_assignments a join scholarship.award_tiers t on t.id = a.tier_id where a.mapping_id = v_map.id and t.percentage is not null;
  v_pct := coalesce(v_tier.percentage, v_s.award_percentage);

  -- CF-247 s2212 (release 289 §1 (c)): an award with several stored rates and none assigned to this course gives no saving
  if v_tier.id is null and (select count(*) from scholarship.award_tiers x where x.scholarship_id = v_s.id and (x.percentage is not null or x.amount is not null)) > 1 then
    v_status:='award_not_structured'; v_reason:='The award has several rates and none is assigned to this course; no saving is worked out.';
    v_code:='award_rate_unassigned';
  elsif v_pct is null or (v_tier.id is null and v_s.award_value_type is distinct from 'percentage') then
    v_status:='award_not_structured'; v_reason:='Percentage calculation requires a structured award_percentage.';
  elsif v_tier.id is null and v_s.award_value_is_maximum then
    v_status:='award_not_structured'; v_reason:='The award is a maximum ("up to"); no saving is worked out.';
  elsif v_s.award_applies_to_fee_type is distinct from 'tuition_fee' then
    v_status:='award_scope_unresolved'; v_reason:='The provider page does not say the percentage is off tuition fees.';
  else
    -- Decision 212: the provider's annual international tuition fee for the course; the scholarship's year when it
    -- states one, otherwise the latest year recorded. s2213: only a live fee (an unverified, withdrawn, replaced or retired one is never used).
    select f.* into v_fee from catalogue.course_fees f
     where f.course_id=v_map.course_id and f.audience='international' and f.fee_type='provider_current_tuition'
       and f.basis in ('annual','indicative_annual','current indicative annual international tuition')
       and f.amount > 0 and coalesce(f.status,'active') = 'active'
       and (v_s.academic_year is null or f.fee_year is null or f.fee_year=v_s.academic_year)
     order by (f.fee_year is not distinct from v_s.academic_year) desc, f.fee_year desc nulls last, f.updated_at desc nulls last
     limit 1;
    if v_fee.id is null then
      -- s2213 (release 288 §5, release 294 §2): a live tuition fee of the university's own in another basis gives no yearly saving and no estimate
      -- s2215 (release 303 §2): a live yearly fee of another year gives the same-year reason, never the basis reason
      select f.* into v_other from catalogue.course_fees f
       where f.course_id=v_map.course_id and f.audience='international' and f.fee_type='provider_current_tuition'
         and f.basis in ('annual','indicative_annual','current indicative annual international tuition')
         and f.amount > 0 and coalesce(f.status,'active') = 'active'
       order by f.fee_year desc nulls last, f.updated_at desc nulls last, f.id
       limit 1;
      if v_other.id is not null then
        v_status:='fee_not_found'; v_code:='yearly_fee_not_same_year';
        v_reason:='No live yearly fee for '||coalesce(v_s.academic_year::text,'the award''s year')||' is recorded for this course (the live yearly fee is for '||coalesce(v_other.fee_year::text,'another year')||'); no saving is worked out from another year''s fee.';
      else
      -- s2215 (release 303 §2): only a basis outside the yearly family counts as another basis
      select f.* into v_other from catalogue.course_fees f
       where f.course_id=v_map.course_id and f.audience='international' and f.fee_type='provider_current_tuition'
         and coalesce(f.basis,'') not in ('annual','indicative_annual','current indicative annual international tuition')
         and f.amount > 0 and coalesce(f.status,'active') = 'active'
       order by f.fee_year desc nulls last, f.updated_at desc nulls last, f.id
       limit 1;
      end if;
      if v_status is not null then
        null;  -- s2215: the same-year reason above
      elsif v_other.id is not null then
        v_status:='not_applicable'; v_code:='fee_basis_not_yearly';
        v_reason:='The university states this course''s fee per '||replace(coalesce(v_other.basis,'another basis'),'_',' ')||', not per year; no yearly saving is worked out from it.';
      elsif exists (select 1 from catalogue.course_fees f where f.course_id=v_map.course_id and f.audience='international' and f.fee_type='provider_current_tuition'
                      and f.basis in ('annual','indicative_annual','current indicative annual international tuition') and f.amount > 0) then
        -- s2213 (release 294 §2): the yearly fee is gone (withdrawn, replaced, retired) or was never verified, and no other yearly fee is live
        v_status:='fee_not_found'; v_code:='yearly_fee_not_live';
        v_reason:='No live yearly fee is recorded for this course (an earlier, replaced or unverified one is not used); no saving is shown, and no estimate is made in its place.';
      else
      -- Decision 247: no annual fee from the provider, ever; estimate one from the registered CRICOS course cost
      select f.* into v_fee from catalogue.course_fees f join pipeline.sources src on src.id = f.source_id
       where f.course_id = v_map.course_id and f.audience in ('international', 'all') and f.fee_type = 'tuition' and f.basis = 'registered_total_course'
         and src.label = 'CRICOS Providers, Courses and Locations' and f.amount > 0 and coalesce(f.status, 'active') = 'active'
       order by f.updated_at desc nulls last, f.id limit 1;
      select case c.duration_unit when 'weeks' then c.duration_value / 52.0 when 'months' then c.duration_value / 12.0 when 'years' then c.duration_value end
        into v_years from catalogue.courses c where c.id = v_map.course_id;
      if v_fee.id is null or coalesce(v_years, 0) <= 0 then
        v_fee := null; v_status:='fee_not_found'; v_reason:='No annual international tuition fee is recorded for this course, and no registered course cost and duration to estimate one.';
      elsif v_s.award_currency_code is not null and v_s.award_currency_code <> v_fee.currency_code then
        v_status:='currency_mismatch'; v_reason:='Scholarship and Course fee currencies differ.';
      else
        v_est := round(v_fee.amount / greatest(v_years, 1), 2);
        v_saving := round(v_est * (v_pct / 100.0), 2);
        v_net := round(v_est - v_saving, 2);
        v_formula := 'estimated annual tuition = registered total course tuition / registered duration in years (at least 1); saving = estimate * (award_percentage / 100), per year';
        v_status := 'calculated';
        v_reason := 'Estimated from the registered CRICOS course cost (Decision 247); replaced by the provider''s annual fee when one is recorded.';
      end if;
      end if;
    elsif exists (select 1 from catalogue.course_fees f where f.course_id=v_map.course_id and f.id<>v_fee.id and f.audience='international'
                    and f.fee_type='provider_current_tuition' and f.basis in ('annual','indicative_annual','current indicative annual international tuition')
                    and f.amount > 0 and coalesce(f.status,'active') = 'active'
                    and f.fee_year is not distinct from v_fee.fee_year and f.amount<>v_fee.amount) then
      v_fee:=null; v_status:='fee_ambiguous'; v_reason:='More than one annual tuition fee is recorded for the same year; a person must settle which applies.';
    elsif v_s.award_currency_code is not null and v_s.award_currency_code<>v_fee.currency_code then
      v_status:='currency_mismatch'; v_reason:='Scholarship and Course fee currencies differ.';
    else
      v_saving:=round(v_fee.amount*(v_pct/100.0),2);
      v_net:=round(v_fee.amount-v_saving,2);
      v_formula:='annual tuition fee * (award_percentage / 100), per year';
      v_status:='calculated';
      v_reason:='Per-year saving from the provider''s annual international tuition fee'||coalesce(' for '||v_fee.fee_year,'')||'.';
    end if;
  end if;

  insert into scholarship.course_financial_calculations(
    mapping_id,scholarship_id,course_id,course_fee_id,calculation_status,
    award_value_type,award_percentage,award_amount,currency_code,fee_amount,fee_type,fee_basis,fee_year,
    scholarship_saving_amount,net_fee_amount,calculation_formula,calculation_reason,
    scholarship_evidence_id,fee_evidence_id,calculated_at,metadata)
  values(
    v_map.id,v_s.id,v_map.course_id,v_fee.id,v_status,
    v_s.award_value_type,v_pct,v_s.award_amount,coalesce(v_s.award_currency_code,v_fee.currency_code),coalesce(v_est,v_fee.amount),v_fee.fee_type,
    case when v_est is not null then 'estimated_annual_from_registered_total' when v_fee.id is not null then 'annual' end,v_fee.fee_year,
    v_saving,v_net,v_formula,v_reason,coalesce(v_map.evidence_id,v_s.evidence_id),v_fee.evidence_id,now(),
    jsonb_build_object('award_duration_basis',v_s.award_duration_basis,'academic_year',v_s.academic_year,'fee_basis_recorded',v_fee.basis,'decision','Decision 212','tier_code',v_tier.tier_code,'tier_id',v_tier.id,'tier_rule',case when v_tier.id is null then null else 's1322 course tier' end,
                       'reason_code',v_code,'fee_seen_id',v_other.id,'fee_seen_basis',v_other.basis,'rule','s2213'))
  on conflict(mapping_id) do update set
    scholarship_id=excluded.scholarship_id,course_id=excluded.course_id,course_fee_id=excluded.course_fee_id,
    calculation_status=excluded.calculation_status,award_value_type=excluded.award_value_type,
    award_percentage=excluded.award_percentage,award_amount=excluded.award_amount,currency_code=excluded.currency_code,
    fee_amount=excluded.fee_amount,fee_type=excluded.fee_type,fee_basis=excluded.fee_basis,fee_year=excluded.fee_year,
    scholarship_saving_amount=excluded.scholarship_saving_amount,net_fee_amount=excluded.net_fee_amount,
    calculation_formula=excluded.calculation_formula,calculation_reason=excluded.calculation_reason,
    scholarship_evidence_id=excluded.scholarship_evidence_id,fee_evidence_id=excluded.fee_evidence_id,
    calculated_at=excluded.calculated_at,metadata=excluded.metadata
  returning * into v_result;
  return v_result;
end $function$;

-- read-back
do $rb$
declare c text := pg_get_functiondef('scholarship.refresh_course_financial_calculation(uuid)'::regprocedure);
begin
  if position('no saving is worked out from another year''''s fee.' in c) = 0
     or position('yearly_fee_not_same_year' in c) = 0
     or position('and coalesce(f.basis,'''') not in (''annual'',''indicative_annual'',''current indicative annual international tuition'')' in c) = 0
     or position('not per year; no yearly saving is worked out from it.' in c) = 0
     or position('The award has several rates and none is assigned to this course; no saving is worked out.' in c) = 0 then
    raise exception 's2215 read-back: the savings calculation is not the new body'; end if;
end $rb$;
