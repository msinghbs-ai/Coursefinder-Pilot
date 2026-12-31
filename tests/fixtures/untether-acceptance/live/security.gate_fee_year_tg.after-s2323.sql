CREATE OR REPLACE FUNCTION security.gate_fee_year_tg()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_y int; v_ahead int; v_held int; v_reason text; v_refresh boolean;
begin
  if new.fee_type is distinct from 'provider_current_tuition' or new.status is distinct from 'active' then return new; end if;
  if coalesce(current_setting('cf.manual_edit', true), '') = 'on' or auth.uid() is not null then return new; end if;
  if security.pipeline_num_v1('gates.fee_year_on', 1) < 1 then return new; end if;
  v_refresh := tg_op = 'UPDATE' and old.status = 'active';
  if v_refresh and old.fee_year is not distinct from new.fee_year then return new; end if;
  v_y := extract(year from now() at time zone 'Australia/Melbourne')::int;
  v_ahead := security.pipeline_num_v1('gates.fee_year_ahead', 1)::int;
  select max(f.fee_year) into v_held from catalogue.course_fees f
   where f.course_id = new.course_id and f.fee_type = new.fee_type and f.audience is not distinct from new.audience and f.status = 'active' and f.id <> new.id
     and f.fee_year between v_y and v_y + v_ahead;  -- only a held year inside the window counts, so a stray year never blocks a correct one
  v_reason := case when new.fee_year is null then 'the source states no fee year'
                   when new.fee_year < v_y then format('fee year %s is before the current year %s', new.fee_year, v_y)
                   when new.fee_year > v_y + v_ahead then format('fee year %s is more than %s year(s) after %s', new.fee_year, v_ahead, v_y)
                   when v_held is not null and new.fee_year < v_held and new.fee_year < security.course_year_in_force_v1(new.course_id) then  /* s2323 */ format('fee year %s is older than the year already held (%s)', new.fee_year, v_held) end;
  if v_reason is null then return new; end if;
  if not v_refresh then new.status := 'unverified'; end if;
  perform security.preadmission_gate_raise_v1('fee_year', 'course', new.course_id, 'provider_current_tuition', new.evidence_id,
    jsonb_build_object('amount', new.amount, 'currency', new.currency_code, 'basis', new.basis, 'fee_year', new.fee_year, 'audience', new.audience),
    v_reason, case when v_refresh then 'notice_active_kept' else 'held' end, new.id::text, jsonb_build_object('held_year', v_held, 'current_year', v_y));
  return new;
end $function$
