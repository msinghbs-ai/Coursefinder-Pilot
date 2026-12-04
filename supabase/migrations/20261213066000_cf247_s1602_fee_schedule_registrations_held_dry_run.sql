-- CF-247 s1602 (S1-Build, 4 Dec 2026; Platform Admin 4 Dec 10:51, item 3): Fees & Intakes registered nine 2027 fee schedules as held for S1 to
-- qualify, but the fee-schedule ETL only received active registrations, so a held one could not even be dry-run.
--   public.svc_fee_schedule_registrations_v2(p_include_held): the same register, with held registrations included and flagged ("held": true) when
--   asked. fee-schedule-etl v0.9.8 asks for them in dry_run only; apply keeps reading v1 (active only) and refuses a held registration.
-- Replaces: nothing (svc_fee_schedule_registrations_v1 is unchanged and stays the reader for capture and apply).
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted. Consumer APIs untouched.

create or replace function public.svc_fee_schedule_registrations_v2(p_include_held boolean DEFAULT false)
 returns jsonb language plpgsql stable security definer set search_path to '' as $function$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return coalesce((select jsonb_object_agg(r.schedule_key, jsonb_strip_nulls(jsonb_build_object('provider_cricos', r.provider_cricos, 'url', r.url, 'fee_year', r.fee_year,
           'basis', r.basis, 'label', r.label, 'format', r.format, 'header', r.header_regex, 'bareAmounts', case when r.bare_amounts then true end, 'codes', to_jsonb(r.codes),
           'captureOnly', case when r.capture_only then true end, 'fee_period', r.fee_period, 'periods_per_year', r.periods_per_year,
           'held', case when r.state = 'held' then true end)))
     from pipeline.fee_schedule_registrations r where r.state = 'active' or (p_include_held and r.state = 'held')), '{}'::jsonb);
end $function$;
revoke all on function public.svc_fee_schedule_registrations_v2(boolean) from public, anon, authenticated;
grant execute on function public.svc_fee_schedule_registrations_v2(boolean) to service_role;
