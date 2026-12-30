-- CF-247 s2225 FeeSchedule-OwnCodeRows (COORD-S1 release 287, name approved by COORD-S1 under the delegation of 26 Dec 22:44: general engine fix;
-- placed first after step 1 by release 351). Stage 2a: the database half of release 287 §1 and §2. No university value:
--   * New generic reader rule key fees.schedule_own_code_cell_patterns (regular expression list, optional): the university's own course code as a
--     whole fee list cell. It is registered here with no value. all.course_code_patterns reads a code from a course page address (a capture group), so
--     it cannot match a list cell. The C1 operation fee_schedule_block reads the new key only for a registration whose rows are keyed by own code.
--   * Two statements a fee list registration may make, beside its existing columns (pipeline.fee_schedule_registrations):
--       row_code          'registry' (default: rows are keyed by the registry code, as every list today) or 'own_code';
--       amount_by_header  false (default) or true: the amount is read under the registration's amount header on every row, never the first amount.
--     With the defaults every registration reads exactly as before.
--   * public.svc_fee_schedule_registrations_v2 hands both on (rowCode, amountByHeader) only when a registration states them, so every registration's
--     answer is byte for byte as before until one is set.
--   * New service route security.fee_schedule_registration_row_reading_set_v1(schedule, row_code, amount_by_header, reason): sets both with a reason,
--     logged in pipeline.admin_control_events with its reverse, as fee_schedule_registration_amount_header_set_v1 does. Platform Admin or the service.
--     amount_by_header needs an amount header already set; own_code needs the key set for the university (else the operation refuses, by name).
-- Release 287 §3 (an own code printed for two courses binds only by the CRICOS code the course's own page prints) is not here: it builds on
-- course_identity_v2 from Identity-EveryCountry (#2629), so there is one identity path. The dispatcher passing the statements to the operation is in
-- fee-schedule-etl/ops-dispatch.ts, which exists only with Untether-Cutover step 1 (#2579).
-- Live definition replaced (read 28 Dec 2026 15:4x AEDT, live head 20261217228210; the migration stops if it differs):
--     public.svc_fee_schedule_registrations_v2(boolean)    definition md5 a534252fd6f9ff0d450f62d58a60d161
-- G3 untouched (no consumer API function reads pipeline.fee_schedule_registrations; checked live). Nothing dropped or deleted. No job, no table, no
-- setting. No temporary objects. Spend: none.
-- CF-247 s2234 FeeSchedule-NamedTableAndColumn (COORD-S1 releases 370 §4 and 400 §2) is carried in this same file, because the gate's dry run
-- applies each migration file alone (it cannot stack a second file on this one): one more statement, table_heading (text, default null: today's
-- reading), handed on as tableHeading only when stated, and its route security.fee_schedule_registration_table_set_v1(schedule, table_heading,
-- reason), refused unless the amount column is named too (amount header and amount_by_header), logged with its reverse.
-- Replaces: public.svc_fee_schedule_registrations_v2(boolean), in place (three optional fields added); nothing else
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2225-fee-schedule-own-code-rows-contract.spec.mjs and tests/uat/cf-247-s2234-fee-schedule-named-table-column-contract.spec.mjs;
-- rolled-back database tests supabase/tests/s2225_fee_schedule_own_code_rows.sql and supabase/tests/s2234_fee_schedule_named_table.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the table and the function definition

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_fee_schedule_registrations_v2(boolean)'::regprocedure)) <> 'a534252fd6f9ff0d450f62d58a60d161' then
    raise exception 's2225 pre-flight: public.svc_fee_schedule_registrations_v2 differs from the definition read'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('fees', 'schedule_own_code_cell_patterns', 'Fee schedule: university''s own course code as a list cell',
        'Patterns for the university''s own course code printed as a whole cell of its fee list (anchored, for example ^...$). Read only for a fee list registration whose rows are keyed by own code (row code own_code); a registry code is then not read from that list. Set it only for the code scheme the university prints.',
        'regex_list', null, 0, 'patterns', 'reader container op fee_schedule_block (C1), s2225', true, 646, 'CF-247 s2225 FeeSchedule-OwnCodeRows (COORD-S1 release 287 §1)')
on conflict do nothing;

alter table pipeline.fee_schedule_registrations
  add column if not exists row_code text not null default 'registry',
  add column if not exists amount_by_header boolean not null default false,
  add column if not exists table_heading text;  -- CF-247 s2234
do $c$
begin
  if not exists (select 1 from pg_constraint where conname = 'fee_schedule_registrations_row_code_check' and conrelid = 'pipeline.fee_schedule_registrations'::regclass) then
    alter table pipeline.fee_schedule_registrations add constraint fee_schedule_registrations_row_code_check check (row_code in ('registry', 'own_code', 'registry_below'));  -- fixed: the operation's closed set (registry_below: s2285)
  end if;
end $c$;
comment on column pipeline.fee_schedule_registrations.row_code is
  'CF-247 s2225 (release 287 §1): registry (default) when the list''s rows are keyed by the registry code, own_code when keyed by the university''s own course code (fees.schedule_own_code_cell_patterns), registry_below (s2285, release 466 §2) when each registry code is printed on the line below its row in a PDF, read only with amount_by_header. Set with security.fee_schedule_registration_row_reading_set_v1.';
comment on column pipeline.fee_schedule_registrations.amount_by_header is
  'CF-247 s2225 (release 287 §2): true when the amount is read under the registration''s amount header (amount_header_quote) on every row; a row whose heading or cell does not read is refused by name. Default false: today''s reading.';

comment on column pipeline.fee_schedule_registrations.table_heading is
  'CF-247 s2234 (release 370 §4, 400 §2): the words printed above the one table this fee list reads; read only with amount_by_header (the amount column named too). Null (default): today''s reading. Set with security.fee_schedule_registration_table_set_v1.';

-- the registrations as the reader and the dispatcher read them: two optional fields, present only when a registration states them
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

CREATE OR REPLACE FUNCTION security.fee_schedule_registration_row_reading_set_v1(p_schedule text, p_row_code text, p_amount_by_header boolean, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2225 (release 287 §1 and §2): how a fee list registration's rows are read: keyed by the registry code or the university's own code, and
-- whether the amount is read under the registration's amount header. Configuration, set with a reason and logged with its reverse.
declare v_before jsonb; v_after jsonb; v_code text := lower(btrim(coalesce(p_row_code, ''))); v_hdr text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if v_code not in ('registry', 'own_code', 'registry_below') then raise exception 'INVALID_INPUT: row code is registry, own_code or registry_below' using errcode = '22023'; end if;  -- fixed: the operation's closed set
  if p_amount_by_header is null then raise exception 'INVALID_INPUT: say whether the amount is read under the amount header' using errcode = '22023'; end if;
  select jsonb_build_object('row_code', r.row_code, 'amount_by_header', r.amount_by_header), r.amount_header_quote into v_before, v_hdr
    from pipeline.fee_schedule_registrations r where r.schedule_key = p_schedule for update;
  if v_before is null then raise exception 'INVALID_INPUT: no such fee list registration' using errcode = '22023'; end if;
  -- CF-247 s2285: a code on the line below its row is read only with its amount column named, and never beside a named table
  if v_code = 'registry_below' and (not p_amount_by_header or exists (select 1 from pipeline.fee_schedule_registrations t where t.schedule_key = p_schedule and t.table_heading is not null)) then
    raise exception 'INVALID_INPUT: registry_below needs the amount read under the amount header, and no table named' using errcode = '22023'; end if;
  if p_amount_by_header and v_hdr is null then
    raise exception 'INVALID_INPUT: set the amount header first (security.fee_schedule_registration_amount_header_set_v1)' using errcode = '22023'; end if;
  update pipeline.fee_schedule_registrations r
     set row_code = v_code, amount_by_header = p_amount_by_header, updated_at = now(), reason = left(btrim(p_reason), 500)
   where r.schedule_key = p_schedule
  returning jsonb_build_object('row_code', r.row_code, 'amount_by_header', r.amount_by_header) into v_after;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('fees', 'fee_schedule_row_reading', p_schedule,
          jsonb_build_object('before', v_before, 'after', v_after, 'reason', btrim(p_reason), 'change_ref', 'CF-247 s2225 (COORD-S1 release 287)',
                             'reverse', format('select security.fee_schedule_registration_row_reading_set_v1(%L, %L, %s, <reason>)', p_schedule,
                                               v_before->>'row_code', v_before->>'amount_by_header')),
          auth.uid());
  return jsonb_build_object('ok', true, 'schedule', p_schedule, 'before', v_before, 'after', v_after);
end $function$;
comment on function security.fee_schedule_registration_row_reading_set_v1(text, text, boolean, text) is
  'CF-247 s2225 (COORD-S1 release 287 §1 and §2): sets a fee list registration''s row code (registry or own_code) and whether its amount is read under its amount header, with a reason; logged in pipeline.admin_control_events with the reverse call.';
revoke all on function security.fee_schedule_registration_row_reading_set_v1(text, text, boolean, text) from public, anon, authenticated;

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
  select r.table_heading, r.amount_by_header and r.row_code <> 'registry_below', r.amount_header_quote into v_before, v_abh, v_hdr  -- s2285: no table is named where the code stands below its row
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
