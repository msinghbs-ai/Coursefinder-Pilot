-- CF-247 s2213 AdmitNow-SavingsRefresh (COORD-S1 release 294, with release 296 §1 and release 298 §3; release 288 §5; name approved by COORD-S1
-- under the Platform Admin's 26 Dec 2026 delegation of engine pull request names, recorded in V743-DECISION-AUTHORITY.md). Generic engine; no
-- university, scholarship, course, address, rate, amount or year in this file.
-- A saving never outlives the fee it was worked out from:
--   1. scholarship.refresh_course_financial_calculation (live after s2212, md5 a91b95cf; same signature), the fee it reads:
--      * only a live fee is used (status active): an unverified, withdrawn, replaced or retired fee never gives a saving, and never makes a
--        same-year pair ambiguous;
--      * no live yearly fee, but a live tuition fee of the university's own in another basis (session, semester, first year, whole course):
--        no saving, not_applicable, the basis named. One amount is never worked out from another, and no estimate is set beside the stated fee;
--      * no live yearly fee, and a yearly fee recorded before (withdrawn, replaced, retired or unverified): no saving, fee_not_found, the reason
--        named, and no fall-back to the CRICOS estimate (the old figure was wrong; an estimate beside it would read as a correction);
--      * the estimate of Decision 247 stays only for a course that never had a yearly fee and has no live fee of the university's own;
--      * s2212's rule stays: an award with several stored rates and none assigned to the course gives no saving.
--      The reason code is kept in the row's metadata (reason_code); the statuses are the table's own (no constraint or column changed).
--   2. security.savings_refresh_courses_v1(courses, publish): works the savings of the named courses out again and, for each course whose
--      savings changed, publishes it through security.gdam_publish_v1 (contract courses, scope fees, as for the fee) in the same step, so both
--      feeds hold the new saving and not the old one (release 296 §1).
--   3. Statement triggers on catalogue.course_fees (insert, update, delete): a write that changes a tuition fee's status, amount, basis, year,
--      audience, type, currency, course or source calls (2) for the courses it touched, inside the writer's own transaction. That is every route
--      that withdraws, replaces, writes or relabels a fee (the withdraw route, the list apply, Admit now, the year relabel and any other writer),
--      with no list of routes kept here. A write that changes nothing the saving reads (a verified date, a note) does nothing.
--   4. security.savings_refresh_v1(courses, reason): the service route for courses already out of date (release 298 §3), at most
--      savings.refresh_batch_max courses a call, one receipt (admin_control_events, area scholarships, action savings_refresh).
--   5. The job scholarship-savings is marked retiring in pipeline.component_register, replaced by AdmitNow-SavingsRefresh (release 298 §3). It
--      stays switched off; no cron job is added, changed or switched on.
-- G2: savings.refresh_on_fee_change_on (default 1) turns (3) off at once; savings.refresh_batch_max limits (4). Service only. G3 untouched: no
-- consumer object is changed; the consumers already read the rows written here, through the existing writers. Nothing dropped or deleted by this
-- file. No table, column, constraint or job added. No temporary objects. Spend: none.
-- Replaces: scholarship.refresh_course_financial_calculation body (md5 a91b95cf, the s2212 form; same signature); the scheduled job scholarship-savings (component register)
-- Retires: the job scholarship-savings (component register status retiring, replaced_by AdmitNow-SavingsRefresh; it stays switched off)
-- Guards: tests/uat/cf-247-s2213-admitnow-savings-refresh-contract.spec.mjs; rolled-back database test supabase/tests/s2213_admitnow_savings_refresh.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definitions and triggers

do $pre$
begin
  if md5(pg_get_functiondef('scholarship.refresh_course_financial_calculation(uuid)'::regprocedure)) <> 'a91b95cfdd0d3ce6480353f52cdd991d' then
    raise exception 's2213 pre-check: the live savings calculation is not the s2212 body this replaces'; end if;
  if to_regproc('security.gdam_publish_v1') is null then  -- by name only (the fixture loader reads a quoted signature as an in-place patch)
    raise exception 's2213 pre-check: security.gdam_publish_v1 is missing'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'savings.refresh_on_fee_change_on', 'Savings: worked out again when a fee changes',
        '1: a write that withdraws, replaces, writes or relabels a tuition fee works the savings of those courses out again in the same step and publishes each course whose saving changed. 0: fee writes leave savings as they are (the service route savings_refresh_v1 still works).',
        'number', '1'::jsonb, 0, 1, 'switch', 3999, 'CF-247 s2213 AdmitNow-SavingsRefresh (COORD-S1 release 294, 296 §1)',
        'Scholarships', 'security.savings_on_fee_change_tg_v1 (s2213)')
on conflict (toolset_key, key) do nothing;
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'savings.refresh_batch_max', 'Savings refresh: most courses in one call',
        'One call of the savings refresh route (security.savings_refresh_v1) works out and publishes the savings of at most this many courses.',
        'number', '50'::jsonb, 1, 500, 'courses', 4000, 'CF-247 s2213 AdmitNow-SavingsRefresh (COORD-S1 release 298 §3)',
        'Scholarships', 'security.savings_refresh_v1 (s2213)')
on conflict (toolset_key, key) do nothing;

-- 1. the calculation: only a live fee; no saving from a fee in another basis; no estimate after a yearly fee is gone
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
      select f.* into v_other from catalogue.course_fees f
       where f.course_id=v_map.course_id and f.audience='international' and f.fee_type='provider_current_tuition'
         and f.amount > 0 and coalesce(f.status,'active') = 'active'
       order by f.fee_year desc nulls last, f.updated_at desc nulls last, f.id
       limit 1;
      if v_other.id is not null then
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

-- 2. work the named courses' savings out again and publish each course whose savings changed (contract courses, scope fees)
create or replace function security.savings_refresh_courses_v1(p_courses uuid[], p_publish boolean default true)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_courses uuid[]; c uuid; v_before text; v_after text; v_changed uuid[] := '{}'::uuid[]; v_n int := 0; v_pub jsonb;
begin
  select array_agg(distinct x) into v_courses from unnest(coalesce(p_courses, '{}'::uuid[])) x
   where x is not null and exists (select 1 from scholarship.course_mappings m where m.course_id = x and m.mapping_state = 'mapped');
  if coalesce(cardinality(v_courses), 0) = 0 then
    return jsonb_build_object('courses', 0, 'changed', 0, 'changed_courses', '[]'::jsonb, 'publish', null);
  end if;
  foreach c in array v_courses loop
    select md5(coalesce(string_agg(concat_ws('|', f.mapping_id, f.calculation_status, f.course_fee_id, f.fee_amount, f.scholarship_saving_amount,
                                             f.net_fee_amount, f.calculation_reason), ',' order by f.mapping_id), ''))
      into v_before from scholarship.course_financial_calculations f where f.course_id = c;
    perform scholarship.refresh_course_financial_calculations(c, null);
    select md5(coalesce(string_agg(concat_ws('|', f.mapping_id, f.calculation_status, f.course_fee_id, f.fee_amount, f.scholarship_saving_amount,
                                             f.net_fee_amount, f.calculation_reason), ',' order by f.mapping_id), ''))
      into v_after from scholarship.course_financial_calculations f where f.course_id = c;
    v_n := v_n + 1;
    if v_after is distinct from v_before then v_changed := v_changed || c; end if;
  end loop;
  if p_publish and cardinality(v_changed) > 0 then
    v_pub := security.gdam_publish_v1(v_changed, 'courses', 'fees');
  end if;
  return jsonb_build_object('courses', v_n, 'changed', cardinality(v_changed), 'changed_courses', to_jsonb(v_changed), 'publish', v_pub);
end $$;
comment on function security.savings_refresh_courses_v1(uuid[], boolean) is
  'CF-247 s2213 AdmitNow-SavingsRefresh: works the savings of the named courses out again (scholarship.refresh_course_financial_calculations) and publishes each course whose savings changed (security.gdam_publish_v1, courses / fees). Called by the fee-change triggers and security.savings_refresh_v1.';
revoke all on function security.savings_refresh_courses_v1(uuid[], boolean) from public, anon, authenticated;
grant execute on function security.savings_refresh_courses_v1(uuid[], boolean) to service_role;

-- 3. a write that changes what a saving reads works those courses out again, in the writer's own step
create or replace function security.savings_on_fee_change_tg_v1()
returns trigger
language plpgsql
security definer
set search_path to ''
as $$
declare v_courses uuid[];
begin
  if security.pipeline_num_v1('savings.refresh_on_fee_change_on', 1) < 1 then return null; end if;
  if tg_op = 'INSERT' then
    select array_agg(distinct n.course_id) into v_courses from new_rows n
     where n.fee_type in ('provider_current_tuition', 'tuition') and n.audience in ('international', 'all');
  elsif tg_op = 'DELETE' then
    select array_agg(distinct o.course_id) into v_courses from old_rows o
     where o.fee_type in ('provider_current_tuition', 'tuition') and o.audience in ('international', 'all');
  else
    select array_agg(distinct x.course_id) into v_courses from (
      select n.course_id from new_rows n join old_rows o on o.id = n.id
       where ((n.fee_type in ('provider_current_tuition', 'tuition') and n.audience in ('international', 'all'))
              or (o.fee_type in ('provider_current_tuition', 'tuition') and o.audience in ('international', 'all')))
         and (n.status, n.amount, n.basis, n.fee_year, n.audience, n.fee_type, n.currency_code, n.course_id, n.source_id)
             is distinct from (o.status, o.amount, o.basis, o.fee_year, o.audience, o.fee_type, o.currency_code, o.course_id, o.source_id)
      union
      select o.course_id from new_rows n join old_rows o on o.id = n.id
       where o.course_id is distinct from n.course_id
         and o.fee_type in ('provider_current_tuition', 'tuition') and o.audience in ('international', 'all')
    ) x;
  end if;
  if coalesce(cardinality(v_courses), 0) > 0 then
    perform security.savings_refresh_courses_v1(v_courses, true);
  end if;
  return null;
end $$;
comment on function security.savings_on_fee_change_tg_v1() is
  'CF-247 s2213 AdmitNow-SavingsRefresh: statement trigger on catalogue.course_fees; a write that changes a tuition fee''s status, amount, basis, year, audience, type, currency, course or source works those courses'' savings out again and publishes the changed ones, in the same step. Off: savings.refresh_on_fee_change_on 0.';
revoke all on function security.savings_on_fee_change_tg_v1() from public, anon, authenticated;

create trigger savings_on_fee_change_ins after insert on catalogue.course_fees
  referencing new table as new_rows for each statement execute function security.savings_on_fee_change_tg_v1();
create trigger savings_on_fee_change_upd after update on catalogue.course_fees
  referencing old table as old_rows new table as new_rows for each statement execute function security.savings_on_fee_change_tg_v1();
create trigger savings_on_fee_change_del after delete on catalogue.course_fees
  referencing old table as old_rows for each statement execute function security.savings_on_fee_change_tg_v1();

-- 4. the service route for courses already out of date: at most savings.refresh_batch_max courses, one receipt
create or replace function security.savings_refresh_v1(p_courses uuid[], p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare v_n int; v_max int; r jsonb; v_receipt bigint;
begin
  if nullif(btrim(coalesce(p_reason, '')), '') is null then raise exception 'INVALID_INPUT: a reason is required'; end if;
  select count(distinct x) into v_n from unnest(coalesce(p_courses, '{}'::uuid[])) x where x is not null;
  if v_n = 0 then raise exception 'INVALID_INPUT: name at least one course'; end if;
  v_max := security.pipeline_num_v1('savings.refresh_batch_max', 50)::int;
  if v_n > v_max then raise exception 'INVALID_INPUT: at most % courses in one call (savings.refresh_batch_max)', v_max; end if;
  r := security.savings_refresh_courses_v1(p_courses, true);
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('scholarships', 'savings_refresh', 'scholarship.course_financial_calculations: ' || v_n || ' courses',
          jsonb_build_object('rule', 's2213', 'reason', p_reason, 'courses', to_jsonb(p_courses), 'result', r), null)
  returning id into v_receipt;
  return r || jsonb_build_object('receipt', v_receipt);
end $$;
comment on function security.savings_refresh_v1(uuid[], text) is
  'CF-247 s2213 AdmitNow-SavingsRefresh: service route; works the savings of the named courses out again and publishes the changed ones; at most savings.refresh_batch_max courses a call; one receipt (admin_control_events, scholarships / savings_refresh). Replaces the scheduled job scholarship-savings (release 298 §3).';
revoke all on function security.savings_refresh_v1(uuid[], text) from public, anon, authenticated;
grant execute on function security.savings_refresh_v1(uuid[], text) to service_role;

-- 5. the scheduled job it replaces is retiring (it stays switched off)
update pipeline.component_register
   set status = 'retiring', replaced_by = 'AdmitNow-SavingsRefresh (s2213: security.savings_on_fee_change_tg_v1, security.savings_refresh_v1)',
       retire_after = current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int, updated_at = now(),
       note = coalesce(nullif(note, ''), 'switched off') || ' | retiring (s2213, release 298 §3)'
 where kind = 'job' and name = 'scholarship-savings' and status is distinct from 'retiring';

-- read-back
do $rb$
declare c text := pg_get_functiondef('scholarship.refresh_course_financial_calculation(uuid)'::regprocedure);
begin
  if position('The award has several rates and none is assigned to this course; no saving is worked out.' in c) = 0
     or position('no saving is shown, and no estimate is made in its place.' in c) = 0
     or position('not per year; no yearly saving is worked out from it.' in c) = 0 then
    raise exception 's2213 read-back: the savings calculation is not the new body'; end if;
  if (select count(*) from pg_trigger t where t.tgrelid = 'catalogue.course_fees'::regclass and t.tgname like 'savings_on_fee_change_%' and not t.tgisinternal) <> 3 then
    raise exception 's2213 read-back: the three fee-change triggers are not in place'; end if;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'savings.refresh_on_fee_change_on')
     or not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'savings.refresh_batch_max') then
    raise exception 's2213 read-back: a setting is missing'; end if;
  if has_function_privilege('authenticated', 'security.savings_refresh_v1(uuid[],text)', 'execute')
     or has_function_privilege('anon', 'security.savings_refresh_courses_v1(uuid[],boolean)', 'execute') then
    raise exception 's2213 read-back: the routes must be service only'; end if;
  if exists (select 1 from cron.job where jobname = 'scholarship-savings' and active) then
    raise exception 's2213 read-back: scholarship-savings must stay switched off'; end if;
end $rb$;
