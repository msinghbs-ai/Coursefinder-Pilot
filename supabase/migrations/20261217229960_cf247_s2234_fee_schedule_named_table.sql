-- CF-247 s2234 FeeSchedule-NamedTableAndColumn (approved by name by COORD-S1 under item 2 of the Platform Admin's delegation list, release 370 §4;
-- release 400 §2). Stage 2: the database half. Built on s2225 (20261217229950, FeeSchedule-OwnCodeRows), which adds amount_by_header. No university value:
--   * One statement a fee list registration may make (pipeline.fee_schedule_registrations.table_heading, text, default null): the words printed above
--     the one table the list reads. Null (every registration today) reads exactly as before.
--   * public.svc_fee_schedule_registrations_v2 hands it on (tableHeading) only when a registration states it, so every answer is as before until set.
--   * New service route security.fee_schedule_registration_table_set_v1(schedule, table_heading, reason): sets or clears it with a reason, logged in
--     pipeline.admin_control_events with its reverse. A table is named only with its amount column named too (amount_by_header true and an amount
--     header set): otherwise refused, as the reader operation refuses it. Platform Admin or the service.
-- The reader operation (fee_schedule_block) reads it as schedule.table_heading (stage 1, same pull request); the dispatcher passing it is in
-- fee-schedule-etl/ops-dispatch.ts, which exists only with Untether-Cutover step 1 (#2579).
-- Live definition replaced: public.svc_fee_schedule_registrations_v2(boolean) as s2225 leaves it (prosrc md5 b174f9b2 before, 11590f52 after).
-- G3 untouched (no consumer API function reads pipeline.fee_schedule_registrations). Nothing dropped or deleted. No job, table or setting. No
-- temporary objects. Spend: none.
-- Replaces: public.svc_fee_schedule_registrations_v2(boolean), in place (one optional field added); nothing else
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2234-fee-schedule-named-table-column-contract.spec.mjs; rolled-back database test supabase/tests/s2234_fee_schedule_named_table.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the table and the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_registrations_v2(boolean)'::regprocedure) <> 'b174f9b212bb8fa75bbbd3e4992fa5ab' then
    raise exception 's2234 pre-flight: public.svc_fee_schedule_registrations_v2 is not the s2225 definition'; end if;
  if to_regprocedure('security.fee_schedule_registration_row_reading_set_v1(text,text,boolean,text)') is null then
    raise exception 's2234 pre-flight: s2225 is not applied'; end if;
end $pre$;

alter table pipeline.fee_schedule_registrations add column if not exists table_heading text;
comment on column pipeline.fee_schedule_registrations.table_heading is
  'CF-247 s2234 (release 370 §4, 400 §2): the words printed above the one table this fee list reads; read only with amount_by_header (the amount column named too). Null (default): today''s reading. Set with security.fee_schedule_registration_table_set_v1.';

CREATE OR REPLACE FUNCTION public.svc_fee_schedule_registrations_v2(p_include_held boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return coalesce((select jsonb_object_agg(r.schedule_key, jsonb_strip_nulls(jsonb_build_object('provider_cricos', r.provider_cricos, 'url', r.url, 'fee_year', r.fee_year,
           'basis', r.basis, 'label', r.label, 'format', r.format, 'header', r.header_regex, 'bareAmounts', case when r.bare_amounts then true end, 'amountHeader', r.amount_header_quote, 'codes', to_jsonb(r.codes),
           'captureOnly', case when r.capture_only then true end, 'fee_period', security.fee_schedule_period_v1(r), 'periods_per_year', r.periods_per_year,
           'held', case when r.state = 'held' then true end,
           'rowCode', case when r.row_code <> 'registry' then r.row_code end, 'amountByHeader', case when r.amount_by_header then true end,  -- CF-247 s2225
           'tableHeading', r.table_heading)))  -- CF-247 s2234: present only when the registration names its table
     from pipeline.fee_schedule_registrations r where r.state = 'active' or (p_include_held and r.state = 'held')), '{}'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION security.fee_schedule_registration_table_set_v1(p_schedule text, p_table_heading text, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2234 (release 370 §4, 400 §2): names the one table a fee list registration reads, by the words printed above it, or clears it (null or
-- blank). Configuration, set with a reason and logged with its reverse. A table is named only when the amount column is named too.
declare v_before text; v_after text; v_abh boolean; v_hdr text; v_new text := nullif(btrim(coalesce(p_table_heading, '')), '');
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if v_new is not null and length(v_new) < 4 then raise exception 'INVALID_INPUT: the table heading is at least four characters' using errcode = '22023'; end if;  -- fixed: the operation's lower bound
  select r.table_heading, r.amount_by_header, r.amount_header_quote into v_before, v_abh, v_hdr
    from pipeline.fee_schedule_registrations r where r.schedule_key = p_schedule for update;
  if not found then raise exception 'INVALID_INPUT: no such fee list registration' using errcode = '22023'; end if;
  if v_new is not null and (v_abh is distinct from true or v_hdr is null) then
    raise exception 'INVALID_INPUT: name the amount column first (amount header and amount_by_header, security.fee_schedule_registration_row_reading_set_v1)' using errcode = '22023'; end if;
  update pipeline.fee_schedule_registrations r set table_heading = v_new, updated_at = now(), reason = left(btrim(p_reason), 500)
   where r.schedule_key = p_schedule returning r.table_heading into v_after;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('fees', 'fee_schedule_table_heading', p_schedule,
          jsonb_build_object('before', v_before, 'after', v_after, 'reason', btrim(p_reason), 'change_ref', 'CF-247 s2234 (COORD-S1 releases 370 §4, 400 §2)',
                             'reverse', format('select security.fee_schedule_registration_table_set_v1(%L, %L, <reason>)', p_schedule, v_before)),
          auth.uid());
  return jsonb_build_object('ok', true, 'schedule', p_schedule, 'before', v_before, 'after', v_after);
end $function$;
comment on function security.fee_schedule_registration_table_set_v1(text, text, text) is
  'CF-247 s2234 (COORD-S1 releases 370 §4 and 400 §2): names (or clears) the one table a fee list registration reads, by the words printed above it, with a reason; refused unless the amount column is named too; logged in pipeline.admin_control_events with the reverse call.';
revoke all on function security.fee_schedule_registration_table_set_v1(text, text, text) from public, anon, authenticated;
grant execute on function security.fee_schedule_registration_table_set_v1(text, text, text) to service_role;

do $rb$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_registrations_v2(boolean)'::regprocedure) <> '11590f529543bcdeabbbe339d183c3d6' then
    raise exception 's2234 read-back: the registrations read is not the s2234 definition'; end if;
  if exists (select 1 from pipeline.fee_schedule_registrations where table_heading is not null) then
    raise exception 's2234 read-back: a registration names a table on the day this is applied'; end if;
  if has_function_privilege('anon', 'security.fee_schedule_registration_table_set_v1(text,text,text)', 'execute')
     or has_function_privilege('authenticated', 'security.fee_schedule_registration_table_set_v1(text,text,text)', 'execute') then
    raise exception 's2234 read-back: the route is open to anon or authenticated'; end if;
end $rb$;
