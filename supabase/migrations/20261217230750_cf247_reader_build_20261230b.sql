-- CF-247 reader_build_20261230b: 4 approved parts in one file, in order, each byte for byte as reviewed (copies in tests/fixtures/migration-parts/reader_build_20261230b).
-- Replaces: what each part names below.
-- Retires: what each part names below.

-- part: 20261217229866_cf247_s2225_fee_schedule_own_code_rows.sql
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

-- part: 20261217229867_cf247_s2238_fee_schedule_group_row.sql
-- CF-247 s2238 FeeSchedule-GroupRow (named in COORD-S1 release 280 §2 on the Platform Admin's answer of 27 Dec 2026, "Use the faculty fee", shown as a
-- programme total, recorded in V743-DECISION-AUTHORITY.md; ordered by release 416 §1). General engine change: no screen, no frozen API (G3 untouched:
-- every function below is a service-role writer or reader, none in pipeline.consumer_api_baseline). Built after Untether-Cutover step 1 (s2197) and
-- FeeSchedule-NamedTableAndColumn (s2225/s2234): it replaces the definitions those leave (md5 checked first) and merges after them.
-- A registered fee list whose basis is a whole-course total may print its amounts by group (for example a faculty), one row per group, one amount column
-- per registered length. Today the verified apply takes only annual and first-year lists, and every row's quote must print its own course code, so such
-- a list writes nothing (S3-FieldConfig's answer to release 280 §2: no configuration can do it). This change:
--   (1) registers four rule keys (configuration, no value set here): fees.schedule_group_row_codes ("CODE=row label"), fees.schedule_group_columns
--       ("weeks=header pattern"), fees.schedule_group_page_names ("row label=group as the course page prints it") and fees.schedule_group_page_patterns
--       (where a course page prints its group, capture group 1);
--   (2) security.fee_schedule_period_v1: a registration whose basis is of the whole-course total family has the course as its period (no registration
--       has such a basis today: checked below), so svc_fee_schedule_registrations_v2 hands on fee_period 'course' and, new, groupRows: true;
--   (3) security.fee_schedule_expected_basis_v1: such a list stores its own basis label (total_indicative), never another family's;
--   (4) security.fee_schedule_register_v2 knows a basis of the total family; security.fee_schedule_source_register_v1 qualifies such a list (the same
--       agreement or schedule-only routes as every list); nothing else in either changes;
--   (5) new security.fee_schedule_group_pick_v1 (+ public.svc_fee_schedule_group_pick_v1 for fee-schedule-etl): each course takes the one column whose
--       registered length equals its own (weeks); any other course is held with its reason;
--   (6) new security.fee_schedule_group_row_check_v1, called by the verified apply for every group row: the course is configured for that row, the quote
--       is the printed row with the amount in its column's own cell and is on the list's stored copy (its page text reading), the column is configured
--       for that length, the registered length is equal, and the course's own bound page prints exactly that group (page text reading of the same
--       bytes). Any failure holds that course, named, and writes nothing for it;
--   (7) public.svc_fee_schedule_apply_verified_v1 takes a whole-course total list (its course period proved by the university's own fees.period_patterns
--       entry for course on the proved heading, as first_year is), carries group rows only for such a list and only such a list carries them, and keeps
--       the proof on each receipt (detail.group) and the held courses in its answer (group_held). Every other list is applied exactly as before.
-- Nothing is divided, annualised or scaled (release 280 §2 "Never"). No catalogue value: no university, faculty, course, word, amount or address here
-- (RULE 0 §5); 'course' is the platform's own period word of the total family (security.fee_basis_family_v1). Nothing dropped or deleted; no table,
-- job or schedule; no temporary objects; no value, rule or registration is set. Spend: none.
-- Replaces: security.fee_schedule_period_v1, security.fee_schedule_expected_basis_v1, security.fee_schedule_register_v2,
--   security.fee_schedule_source_register_v1, public.svc_fee_schedule_registrations_v2 and public.svc_fee_schedule_apply_verified_v1, each in place
--   (a whole-course total list added; every other list unchanged)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2238-fee-schedule-group-row-contract.spec.mjs; rolled-back trial supabase/tests/s2238_group_row_trial.sql (run after the s2197 and s2225 files)
set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) is distinct from 'da6c8840faae06ca3534778fbcc4384b' then
    raise exception 's2238 pre-flight: public.svc_fee_schedule_apply_verified_v1 is not the s2197 definition this change replaces'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_registrations_v2(boolean)'::regprocedure) is distinct from '11590f529543bcdeabbbe339d183c3d6' then
    raise exception 's2238 pre-flight: public.svc_fee_schedule_registrations_v2 is not the s2234 definition this change replaces'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure) is distinct from '8010d7a5343177ed2ec52e1b9669d23d' then
    raise exception 's2238 pre-flight: security.fee_schedule_source_register_v1 differs from the live definition read'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.fee_schedule_register_v2(uuid,text,integer,text,text,text,text,text,text,text[])'::regprocedure) is distinct from '22a1ef296ca49f9c06019bc125da337a' then
    raise exception 's2238 pre-flight: security.fee_schedule_register_v2 differs from the live definition read'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.fee_schedule_period_v1(pipeline.fee_schedule_registrations)'::regprocedure) is distinct from 'f512f75b97ba7bd984a2ed7ca837ee18' then
    raise exception 's2238 pre-flight: security.fee_schedule_period_v1 differs from the live definition read'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.fee_schedule_expected_basis_v1(pipeline.fee_schedule_registrations)'::regprocedure) is distinct from 'a96558f7dbfdd58eecdfa5fc40ec79ed' then
    raise exception 's2238 pre-flight: security.fee_schedule_expected_basis_v1 differs from the live definition read'; end if;
  if exists (select 1 from pipeline.fee_schedule_registrations r where security.fee_basis_family_v1(r.basis) = 'total') then
    raise exception 's2238 pre-flight: a registration already has a whole-course total basis; the period change would move it'; end if;
  if exists (select 1 from pipeline.reader_rule_keys where field = 'fees' and rule_key in ('schedule_group_row_codes', 'schedule_group_columns', 'schedule_group_page_names', 'schedule_group_page_patterns')) then
    raise exception 's2238 pre-flight: a group rule key is already registered'; end if;
  perform set_config('s2238.digest', (select coalesce(string_agg(r.schedule_key || '=' || security.fee_schedule_rules_digest_v1(pr.provider_id), ',' order by r.schedule_key), '')
    from pipeline.fee_schedule_registrations r join catalogue.provider_registrations pr on lower(pr.registration_scheme) = 'cricos' and pr.status = 'active'
     and upper(btrim(pr.registration_code)) = upper(btrim(r.provider_cricos))), true);
  perform set_config('s2238.regs', md5(public.svc_fee_schedule_registrations_v2(true)::text), true);
  perform set_config('s2238.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

-- (1) The four rule keys (configuration; no value is set here). With none set, nothing changes for any list.
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values
  ('fees', 'schedule_group_row_codes', 'Fee schedule: courses of each group row',
   'For a whole-course total fee list that prints its amounts by group (for example a faculty), not by course: one entry per course, "CODE=row label", where the row label is exactly the first cell of the group''s row as printed on the list. Only the courses named here take a group amount; a code named twice is refused.',
   'text_list', null, 0, 'entries', 'fee-schedule-etl group-rows.ts; security.fee_schedule_group_row_check_v1 (s2238)', true, 647, 'CF-247 s2238 FeeSchedule-GroupRow (COORD-S1 release 416 §1)'),
  ('fees', 'schedule_group_columns', 'Fee schedule: group amount columns and their registered length',
   'For a group-row fee list: one entry per amount column, "weeks=header pattern". The column is found by its printed header words; a course takes the column whose weeks equal its own registered length, and a course of any other length is held. Two entries for one length are refused.',
   'text_list', null, 0, 'entries', 'fee-schedule-etl group-rows.ts; security.fee_schedule_group_pick_v1; security.fee_schedule_group_row_check_v1 (s2238)', true, 648, 'CF-247 s2238 FeeSchedule-GroupRow (COORD-S1 release 416 §1)'),
  ('fees', 'schedule_group_page_names', 'Fee schedule: the group as each course''s own page prints it',
   'For a group-row fee list: one entry per group row, "row label=group as printed on the course page" (for example the faculty''s full name). A course takes its group''s amount only when its own bound page prints exactly this group and no other.',
   'text_list', null, 0, 'entries', 'security.fee_schedule_group_row_check_v1 (s2238)', true, 649, 'CF-247 s2238 FeeSchedule-GroupRow (COORD-S1 release 416 §1)'),
  ('fees', 'schedule_group_page_patterns', 'Fee schedule: where a course page prints its group',
   'For a group-row fee list: patterns over the course page''s text whose first capture group is the group the page prints in its labelled place (for example the line under the page''s faculty label). A page with no such group, or two different groups, is held.',
   'regex_list', null, 0, 'patterns', 'security.fee_schedule_group_row_check_v1 (s2238)', true, 650, 'CF-247 s2238 FeeSchedule-GroupRow (COORD-S1 release 416 §1)')
on conflict do nothing;

-- (2) The registration's period: a basis of the whole-course total family has the course as its period (no registration has one today).
CREATE OR REPLACE FUNCTION security.fee_schedule_period_v1(p_reg pipeline.fee_schedule_registrations)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  -- CF-247 s2021: a registration's effective printed period
  -- CF-247 s2238 FeeSchedule-GroupRow: a whole-course total list (its basis of the total family) is for the whole course
  select coalesce(p_reg.printed_period, case when security.fee_basis_family_v1(p_reg.basis) = 'total' then 'course' end, p_reg.fee_period)  -- fixed: the platform's period word for a whole course (security.fee_basis_family_v1)
$function$;

-- (3) The basis a row stores: the registration's own basis when it is of the same family as its period (annual as before, and now the total family)
CREATE OR REPLACE FUNCTION security.fee_schedule_expected_basis_v1(p_reg pipeline.fee_schedule_registrations)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select case when security.fee_basis_family_v1(coalesce(security.fee_schedule_period_v1(p_reg), 'year')) = 'annual' then p_reg.basis
              -- CF-247 s2238: a whole-course total list stores its own basis label (for example total_indicative), never another family's
              when security.fee_basis_family_v1(security.fee_schedule_period_v1(p_reg)) = 'total' and security.fee_basis_family_v1(p_reg.basis) = 'total' then p_reg.basis
              else security.fee_basis_family_v1(security.fee_schedule_period_v1(p_reg)) end
$function$;

-- (4) The "key=value" entries of a text-list rule value for one key (case ignored on the key; blank values never count)
CREATE OR REPLACE FUNCTION security.fee_schedule_group_entries_v1(p_value jsonb, p_key text)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select coalesce(array_agg(btrim(substr(x.e, strpos(x.e, '=') + 1)) order by x.o), '{}'::text[])
    from jsonb_array_elements_text(case when jsonb_typeof(p_value) = 'array' then p_value else '[]'::jsonb end) with ordinality x(e, o)
   where strpos(x.e, '=') > 1 and btrim(substr(x.e, strpos(x.e, '=') + 1)) <> ''
     and upper(btrim(split_part(x.e, '=', 1))) = upper(btrim(coalesce(p_key, '')))
$function$;
comment on function security.fee_schedule_group_entries_v1(jsonb, text) is
  'CF-247 s2238 FeeSchedule-GroupRow: the values of the "key=value" entries of a text-list rule value (fees.schedule_group_*) for one key.';

-- (5) The column each course takes: exactly one candidate row whose column length equals the course's registered weeks
CREATE OR REPLACE FUNCTION security.fee_schedule_group_pick_v1(p_provider uuid, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2238 FeeSchedule-GroupRow (COORD-S1 release 416 §1): a group-row list gives each configured course one candidate per amount column, each
-- carrying the registered length the column is for (group_weeks). The course takes the one column whose length equals its own registered length
-- (catalogue.courses duration in weeks). None (for example a course registered for a length no column is for), two, or no single active course of
-- this university with that registry code: the course is held with its reason. Nothing is divided, scaled or written here.
declare v_code text; v_ids uuid[]; v_dv numeric; v_du text; v_hit jsonb; v_rows jsonb := '[]'::jsonb; v_held jsonb := '[]'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then raise exception 'INVALID_INPUT: the candidate rows are an array' using errcode = '22023'; end if;
  for v_code in select distinct upper(btrim(coalesce(r->>'course_cricos', ''))) from jsonb_array_elements(p_rows) r order by 1 loop
    select array_agg(distinct c.id), min(c.duration_value), min(lower(coalesce(c.duration_unit, ''))) into v_ids, v_dv, v_du
      from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id and c.lifecycle_status = 'active' and c.provider_id = p_provider
     where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = v_code;
    if v_code = '' or coalesce(cardinality(v_ids), 0) <> 1 then
      v_held := v_held || jsonb_build_array(jsonb_build_object('code', v_code, 'reason', 'NOT_ONE_ACTIVE_COURSE')); continue;
    end if;
    if v_du <> 'weeks' or v_dv is null then
      v_held := v_held || jsonb_build_array(jsonb_build_object('code', v_code, 'reason', 'REGISTERED_LENGTH_NOT_IN_WEEKS')); continue;
    end if;
    select jsonb_agg(r) into v_hit from jsonb_array_elements(p_rows) r
     where upper(btrim(coalesce(r->>'course_cricos', ''))) = v_code and coalesce(r->>'group_weeks', '') ~ '^[0-9]{1,4}$' and (r->>'group_weeks')::numeric = v_dv;
    if coalesce(jsonb_array_length(v_hit), 0) = 0 then
      v_held := v_held || jsonb_build_array(jsonb_build_object('code', v_code, 'reason', 'REGISTERED_LENGTH_DIFFERS', 'registered_weeks', v_dv)); continue;
    end if;
    if jsonb_array_length(v_hit) > 1 then
      v_held := v_held || jsonb_build_array(jsonb_build_object('code', v_code, 'reason', 'TWO_COLUMNS_FOR_ONE_LENGTH', 'registered_weeks', v_dv)); continue;
    end if;
    v_rows := v_rows || v_hit;
  end loop;
  return jsonb_build_object('rows', v_rows, 'held', v_held);
end $function$;
comment on function security.fee_schedule_group_pick_v1(uuid, jsonb) is
  'CF-247 s2238 FeeSchedule-GroupRow: the one candidate row of each course whose amount column is for its registered length (weeks); others held with a reason.';
revoke all on function security.fee_schedule_group_pick_v1(uuid, jsonb) from public, anon, authenticated;
grant execute on function security.fee_schedule_group_pick_v1(uuid, jsonb) to service_role;

CREATE OR REPLACE FUNCTION public.svc_fee_schedule_group_pick_v1(p_provider_cricos text, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2238: the fee-schedule-etl entry point of security.fee_schedule_group_pick_v1, by the list's provider registry code (one provider only)
declare v_provider uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select min(pr.provider_id::text)::uuid into v_provider from catalogue.provider_registrations pr
   where pr.status = 'active' and lower(pr.registration_scheme) = 'cricos' and upper(btrim(pr.registration_code)) = upper(btrim(coalesce(p_provider_cricos, '')))
  having count(distinct pr.provider_id) = 1;
  if v_provider is null then raise exception 'INVALID_INPUT: no single provider has that registry code' using errcode = '22023'; end if;
  return security.fee_schedule_group_pick_v1(v_provider, p_rows);
end $function$;
comment on function public.svc_fee_schedule_group_pick_v1(text, jsonb) is
  'CF-247 s2238 FeeSchedule-GroupRow: service-role entry point of security.fee_schedule_group_pick_v1 for fee-schedule-etl (not a consumer API).';
revoke all on function public.svc_fee_schedule_group_pick_v1(text, jsonb) from public, anon, authenticated;
grant execute on function public.svc_fee_schedule_group_pick_v1(text, jsonb) to service_role;

-- (6) The proof of one group row for its one course, used by the verified apply before anything is written
CREATE OR REPLACE FUNCTION security.fee_schedule_group_row_check_v1(p_provider uuid, p_course uuid, p_row jsonb, p_list_text text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2238 FeeSchedule-GroupRow (COORD-S1 release 416 §1; release 280 §2 on the Platform Admin's answer of 27 Dec 2026): a group row is written
-- for its course only when every proof holds, each from configuration or a stored document, never from this code:
--   (a) the course is configured for exactly this row (fees.schedule_group_row_codes);
--   (b) the quote is the printed row: its first cell is the row label, the amount with its currency sign is the column's own cell, and the row and the
--       column header are printed on the list's own stored copy (its page text reading, p_list_text);
--   (c) the column is configured for this length (fees.schedule_group_columns) and its printed header matches;
--   (d) the course's registered length (weeks) equals the column's;
--   (e) the course's own bound, held page prints exactly one group in its labelled place (fees.schedule_group_page_patterns, group 1, on the page
--       text reading of the same bytes) and it is this row's group as the page prints it (fees.schedule_group_page_names).
-- Answers {proof} or {reason, detail}. Reads only; writes nothing. Nothing is divided, annualised or scaled (release 280 §2 "Never").
declare
  v_code text := upper(btrim(coalesce(p_row->>'course_cricos', '')));
  v_label text := regexp_replace(btrim(coalesce(p_row->>'group_row', '')), '\s+', ' ', 'g');
  v_col text := regexp_replace(btrim(coalesce(p_row->>'group_column', '')), '\s+', ' ', 'g');
  v_quote text := coalesce(p_row->>'quote', '');
  v_amount numeric; v_cell int; v_weeks int; v_rows text[]; v_cols text[]; v_names text[]; v_pats jsonb;
  v_dv numeric; v_du text; v_ev uuid; v_sha text; v_url text; v_text text; v_job uuid; v_build text; v_found text[];
  flat_list text := lower(regexp_replace(coalesce(p_list_text, ''), '\s+', ' ', 'g'));
begin
  if v_code = '' or v_label = '' or v_col = '' or coalesce(p_row->>'group_cell', '') !~ '^[0-9]{1,3}$' or coalesce(p_row->>'group_weeks', '') !~ '^[0-9]{1,4}$'
     or coalesce(p_row->>'amount', '') !~ '^[0-9]+(\.[0-9]+)?$' then
    return jsonb_build_object('reason', 'GROUP_ROW_INCOMPLETE');
  end if;
  v_amount := (p_row->>'amount')::numeric; v_cell := (p_row->>'group_cell')::int; v_weeks := (p_row->>'group_weeks')::int;
  -- (a)
  v_rows := security.fee_schedule_group_entries_v1(security.reader_rule_v1(p_provider, 'fees', 'schedule_group_row_codes', null), v_code);
  if cardinality(v_rows) <> 1 or regexp_replace(v_rows[1], '\s+', ' ', 'g') <> v_label then return jsonb_build_object('reason', 'GROUP_CODE_NOT_CONFIGURED_FOR_ROW'); end if;
  -- (b)
  if regexp_replace(btrim(split_part(v_quote, ' | ', 1)), '\s+', ' ', 'g') <> v_label then return jsonb_build_object('reason', 'GROUP_QUOTE_NOT_THE_ROW'); end if;
  if v_cell < 2 or replace(btrim(split_part(v_quote, ' | ', v_cell)), ',', '') !~ ('^[$][[:space:]]*' || security.fee_amount_forms_rx_v1(v_amount, p_provider)) then
    return jsonb_build_object('reason', 'GROUP_AMOUNT_NOT_IN_ITS_COLUMN');
  end if;
  if flat_list = '' then return jsonb_build_object('reason', 'LIST_TEXT_NOT_READ'); end if;
  if position(lower(regexp_replace(replace(v_quote, ' | ', ' '), '\s+', ' ', 'g')) in flat_list) = 0 or position(lower(v_col) in flat_list) = 0 then
    return jsonb_build_object('reason', 'GROUP_ROW_NOT_ON_LIST_COPY');
  end if;
  -- (c)
  v_cols := security.fee_schedule_group_entries_v1(security.reader_rule_v1(p_provider, 'fees', 'schedule_group_columns', null), v_weeks::text);
  if cardinality(v_cols) <> 1 or v_col !~* v_cols[1] then return jsonb_build_object('reason', 'GROUP_COLUMN_NOT_CONFIGURED'); end if;
  -- (d)
  select c.duration_value, lower(coalesce(c.duration_unit, '')) into v_dv, v_du from catalogue.courses c where c.id = p_course;
  if v_du <> 'weeks' or v_dv is distinct from v_weeks::numeric then
    return jsonb_build_object('reason', 'REGISTERED_LENGTH_DIFFERS', 'detail', jsonb_build_object('registered', v_dv, 'unit', v_du, 'column_weeks', v_weeks));
  end if;
  -- (e)
  v_names := security.fee_schedule_group_entries_v1(security.reader_rule_v1(p_provider, 'fees', 'schedule_group_page_names', null), v_label);
  if cardinality(v_names) <> 1 then return jsonb_build_object('reason', 'GROUP_PAGE_NAME_NOT_CONFIGURED'); end if;
  v_pats := security.reader_rule_v1(p_provider, 'fees', 'schedule_group_page_patterns', null);
  if jsonb_typeof(v_pats) is distinct from 'array' or jsonb_array_length(v_pats) = 0 then return jsonb_build_object('reason', 'RULE_KEY_MISSING:fees.schedule_group_page_patterns'); end if;
  select g.evidence_id, e.content_hash, e.source_url into v_ev, v_sha, v_url
    from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.valid_to is null
   where g.course_id = p_course and g.status = 'bound' and g.read_status = 'read';
  if v_ev is null or security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then return jsonb_build_object('reason', 'OWN_PAGE_NOT_BOUND'); end if;
  select r.output->>'text', r.job_id, r.reader_build into v_text, v_job, v_build from pipeline.reader_job_results r
   where r.evidence_id = v_ev and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = v_sha
     and coalesce(r.output->>'text_truncated', 'false') <> 'true' and coalesce(r.output->>'text', '') <> ''
   order by r.recorded_at desc limit 1;
  if v_text is null then return jsonb_build_object('reason', 'OWN_PAGE_TEXT_NOT_READ', 'detail', jsonb_build_object('evidence_id', v_ev)); end if;
  select array_agg(distinct regexp_replace(btrim(m[1]), '\s+', ' ', 'g')) into v_found
    from jsonb_array_elements_text(v_pats) p cross join lateral regexp_matches(v_text, p, 'g') m
   where nullif(btrim(coalesce(m[1], '')), '') is not null;
  if coalesce(cardinality(v_found), 0) = 0 then return jsonb_build_object('reason', 'OWN_PAGE_PRINTS_NO_GROUP', 'detail', jsonb_build_object('evidence_id', v_ev)); end if;
  if cardinality(v_found) > 1 then return jsonb_build_object('reason', 'OWN_PAGE_PRINTS_TWO_GROUPS', 'detail', jsonb_build_object('evidence_id', v_ev, 'printed', to_jsonb(v_found))); end if;
  if v_found[1] <> regexp_replace(v_names[1], '\s+', ' ', 'g') then
    return jsonb_build_object('reason', 'OWN_PAGE_PRINTS_ANOTHER_GROUP', 'detail', jsonb_build_object('evidence_id', v_ev, 'printed', v_found[1]));
  end if;
  return jsonb_build_object('proof', jsonb_build_object('row', v_label, 'column', v_col, 'cell', v_cell, 'weeks', v_weeks, 'registered_weeks', v_dv,
    'page', jsonb_build_object('evidence_id', v_ev, 'sha256', v_sha, 'url', v_url, 'group', v_found[1], 'reading_job', v_job, 'reader_build', v_build)));
end $function$;
comment on function security.fee_schedule_group_row_check_v1(uuid, uuid, jsonb, text) is
  'CF-247 s2238 FeeSchedule-GroupRow: the proof of one group row for its course (configured row and column, the printed row and amount cell on the list copy, registered length, the course''s own page printing the group). Reads only.';
revoke all on function security.fee_schedule_group_row_check_v1(uuid, uuid, jsonb, text) from public, anon, authenticated;
grant execute on function security.fee_schedule_group_row_check_v1(uuid, uuid, jsonb, text) to service_role;

-- (2b) The registrations read hands on groupRows for a whole-course total list (none today)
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
           'tableHeading', r.table_heading,  -- CF-247 s2234: present only when the registration names its table
           'groupRows', case when security.fee_basis_family_v1(r.basis) = 'total' then true end)))  -- CF-247 s2238: a whole-course total list is read by its group rows
     from pipeline.fee_schedule_registrations r where r.state = 'active' or (p_include_held and r.state = 'held')), '{}'::jsonb);
end $function$;

-- (4) register_v2 knows a basis of the total family; source_register_v1 qualifies a whole-course total list
CREATE OR REPLACE FUNCTION security.fee_schedule_register_v2(p_provider uuid, p_url text, p_fee_year integer, p_basis text, p_fee_period text, p_label text, p_reason text, p_state text DEFAULT 'active'::text, p_format text DEFAULT NULL::text, p_codes text[] DEFAULT NULL::text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s1990: fee_schedule_register_v1, plus an optional code list: a registration that lists codes covers only those rows, for its stated period,
-- and may sit beside the list's other registrations of the same year when no other registration of that list and year lists the same codes.
-- The checks are v1's (address, own host, rolling year, known basis and period, state, label, one CRICOS provider code).
declare v_codes text[] := array(select distinct upper(btrim(k)) from unnest(coalesce(p_codes, '{}'::text[])) k where nullif(btrim(k), '') is not null order by 1);
        v_cricos text; v_url text := btrim(coalesce(p_url, '')); v_key text; v_now int := extract(year from (now() at time zone 'Australia/Melbourne'))::int;
        r pipeline.fee_schedule_registrations;
begin
  if cardinality(v_codes) = 0 then
    return security.fee_schedule_register_v1(p_provider, p_url, p_fee_year, p_basis, p_fee_period, p_label, p_reason, p_state, p_format);
  end if;
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if v_url !~ '^https://[^/?#@[:space:]]+' or v_url ~ '[[:space:]]' or length(v_url) > 1000 then raise exception 'INVALID_INPUT: one https address' using errcode = '22023'; end if;
  if security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then raise exception 'INVALID_INPUT: the list must be on the university''s own host' using errcode = '22023'; end if;
  if p_fee_year is null or p_fee_year < v_now - 1 or p_fee_year > v_now + security.pipeline_num_v1('lookups.intake_years_ahead', 2)::int then
    raise exception 'INVALID_INPUT: the year is outside the rolling window' using errcode = '22023';
  end if;
  -- CF-247 s2238: a basis of the whole-course total family is known too (a listed-code total list is read by its group rows only)
  if coalesce(p_basis, '') not in (select distinct x.basis from pipeline.fee_schedule_registrations x) and security.fee_basis_family_v1(p_basis) is distinct from 'total' then raise exception 'INVALID_INPUT: unknown basis %', p_basis using errcode = '22023'; end if;
  if coalesce(p_fee_period, '') not in ('year', 'session', 'semester', 'trimester') then raise exception 'INVALID_INPUT: unknown fee period' using errcode = '22023'; end if;  -- fixed: the table's own check
  if coalesce(p_state, '') not in ('active', 'held') then raise exception 'INVALID_INPUT: the state is active or held' using errcode = '22023'; end if;
  if coalesce(btrim(p_label), '') = '' then raise exception 'INVALID_INPUT: a label is required' using errcode = '22023'; end if;
  if exists (select 1 from unnest(v_codes) k where not exists (
       select 1 from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
        where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = k)) then
    raise exception 'INVALID_INPUT: every listed code is an active CRICOS code of this university' using errcode = '22023';
  end if;
  select min(upper(btrim(pr.registration_code))) into v_cricos from catalogue.provider_registrations pr
   where pr.provider_id = p_provider and lower(pr.registration_scheme) = 'cricos' and coalesce(pr.status, 'active') not in ('inactive', 'cancelled', 'archived')
  having count(distinct upper(btrim(pr.registration_code))) = 1;
  if v_cricos is null then raise exception 'INVALID_INPUT: the university has no single CRICOS provider code' using errcode = '22023'; end if;
  if exists (select 1 from pipeline.fee_schedule_registrations x cross join lateral unnest(coalesce(x.codes, '{}'::text[])) k
              where x.provider_cricos = v_cricos and x.url = v_url and x.fee_year = p_fee_year and x.state <> 'retired' and upper(btrim(k)) = any (v_codes)) then
    return jsonb_build_object('registered', false, 'reason', 'CODES_ALREADY_REGISTERED');
  end if;
  v_key := lower(v_cricos) || '_' || p_fee_year || '_' || left(md5(v_url || '|' || array_to_string(v_codes, ',') || '|' || p_fee_period), 12);  -- fixed: the key's own form
  if exists (select 1 from pipeline.fee_schedule_registrations x where x.schedule_key = v_key) then
    return jsonb_build_object('registered', false, 'reason', 'ALREADY_REGISTERED', 'schedule_key', v_key);
  end if;
  insert into pipeline.fee_schedule_registrations(schedule_key, provider_cricos, url, fee_year, basis, label, format, fee_period, codes, state, reason)
  values (v_key, v_cricos, v_url, p_fee_year, p_basis, btrim(p_label), p_format, p_fee_period, v_codes, p_state, btrim(p_reason))
  returning * into r;
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('fee_schedules', 'fee_schedule_register', v_key,
          jsonb_build_object('provider_id', p_provider, 'provider_cricos', v_cricos, 'url', v_url, 'fee_year', p_fee_year, 'basis', p_basis, 'fee_period', p_fee_period,
                             'codes', to_jsonb(v_codes), 'state', p_state, 'reason', btrim(p_reason),
                             'by', coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user), 'change_ref', 'CF-247 s1990'));
  return jsonb_build_object('registered', true, 'schedule_key', r.schedule_key, 'state', r.state, 'fee_year', r.fee_year, 'codes', to_jsonb(v_codes));
end $function$;

CREATE OR REPLACE FUNCTION security.fee_schedule_source_register_v1(p_schedule text, p_config jsonb, p_evidence uuid, p_sha256 text, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 reg pipeline.fee_schedule_registrations; provider catalogue.providers; artifact pipeline.evidence_artifacts;
 src pipeline.sources; qual pipeline.course_fact_source_qualifications; system_id uuid; preview jsonb;
 threshold numeric:=greatest(0.95,security.pipeline_num_v1('mapping.activate_min_agree',0.95));
 v_route text:='same_year_agreement';  -- s1804
 v_parent jsonb;  -- CF-247 s2012
begin
 select * into strict reg from pipeline.fee_schedule_registrations where schedule_key=p_schedule for share;
 if reg.state<>'active' or reg.capture_only or (public.svc_fee_schedule_registrations_v2(false)->p_schedule) is distinct from p_config
    or not ((reg.basis in ('annual','indicative_annual') and security.fee_schedule_period_v1(reg) is distinct from 'first_year')
            or (reg.basis = 'first_year' and security.fee_schedule_period_v1(reg) = 'first_year') /* CF-247 s2021 */
            or (security.fee_basis_family_v1(reg.basis) = 'total' and security.fee_schedule_period_v1(reg) = 'course')) /* CF-247 s2238: a whole-course total list */ or coalesce(btrim(security.fee_schedule_period_v1(reg)),'')='' then
   raise exception 'Registration is held, changed or names no printed fee period'; end if;  -- PR-A A5: a per-period list is kept as printed
 select distinct p.* into strict provider from catalogue.providers p join catalogue.provider_registrations r on r.provider_id=p.id
 join ref.countries c on c.id=p.country_id where c.iso_alpha2='AU' and lower(r.registration_scheme)='cricos'
   and upper(btrim(r.registration_code))=upper(btrim(reg.provider_cricos));
 select * into strict artifact from pipeline.evidence_artifacts e where e.id=p_evidence and e.storage_path is not null
   and e.content_hash=p_sha256 and p_sha256 ~ '^[0-9a-f]{64}$' and e.source_url=reg.url
   and (e.entity_id=provider.id or e.metadata->>'provider_id'=provider.id::text
        or (e.entity_id is null and coalesce(e.metadata->>'provider_id','')='' and security.provider_page_host_v1(provider.id,e.source_url)='own'));  -- s1993
 if security.provider_page_host_v1(provider.id,reg.url) is distinct from 'own' then raise exception 'Schedule host is not provider-owned'; end if;
 if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) not between 1 and 3000 then raise exception 'Empty or invalid schedule'; end if;
 if exists(select from jsonb_to_recordset(p_rows) x(course_cricos text,amount numeric) where x.course_cricos is null or x.amount is null
    or not(x.amount>0 and x.amount<'Infinity'::numeric) or (cardinality(reg.codes)>0 and not(x.course_cricos=any(reg.codes)))) then raise exception 'Unusable or outside-scope fee'; end if;
 with codes as (select upper(btrim(x.course_cricos)) code,min(x.amount) amount from jsonb_to_recordset(p_rows) x(course_cricos text,amount numeric)
    group by upper(btrim(x.course_cricos)) having count(*)=1),
 bound as (select b.code,b.amount,x.course_id course from codes b cross join lateral security.fee_schedule_bind_v1(provider.id,b.code,null) x  -- s1804
    where x.course_id is not null and x.conflict is null),
 matches as (select b.code,bool_and(coalesce(f.currency_code='AUD' and f.amount>0 and (
    (security.fee_basis_family_v1(f.basis) is not distinct from security.fee_basis_family_v1(security.fee_schedule_period_v1(reg)) and f.amount=b.amount)  -- PR-A A5: same period only
    or (security.fee_basis_family_v1(security.fee_schedule_period_v1(reg))='annual' and f.basis in ('total','total_indicative') and y.years>0 and y.years<1 and
       (f.amount=b.amount or abs(f.amount-b.amount*y.years)<=1))
    -- v7.2 close (COORD addition iii): an annual admitted fee and a per-period list fee agree through the registration's periods_per_year (the check only;
    -- fees stay as printed)
    or (security.fee_basis_family_v1(f.basis)='annual' and security.fee_basis_family_v1(security.fee_schedule_period_v1(reg)) is distinct from 'annual'
        and coalesce(reg.periods_per_year,0)>0 and abs(f.amount-b.amount*reg.periods_per_year)<=1)),false)) agreed
    from bound b join catalogue.courses c on c.id=b.course
    cross join lateral (select case lower(c.duration_unit) when 'weeks' then c.duration_value/52.0 when 'months' then c.duration_value/12.0
       when 'semesters' then c.duration_value/2.0 when 'years' then c.duration_value end years) y
    join catalogue.course_fees f on f.course_id=b.course and f.fee_type='provider_current_tuition' and f.fee_year=reg.fee_year
       and f.audience='international' and coalesce(f.status,'active')='active' group by b.code)
 select jsonb_build_object('rows',jsonb_array_length(p_rows),'bound',(select count(*) from bound),'compared',count(*),
    'agreed',count(*) filter(where agreed),'agreement',(count(*) filter(where agreed))::numeric/nullif(count(*),0),'minimum',threshold)
 into preview from matches;
 -- CF-247 s2012: a scoped registration with nothing comparable may inherit the identical document's qualification (fail closed)
 if (preview->>'compared')::int=0 then v_parent:=security.fee_schedule_scoped_inherit_v1(p_schedule,provider.id,artifact.id,p_sha256,p_rows,preview); end if;
 -- s1804 (COORD-20261208-429): a schedule-only university (no same-year fee to compare) is registered on its bound rows, read from the retained bytes
 if (preview->>'compared')::int=0 and security.pipeline_num_v1('mapping.schedule_only_on',1)>=1
    and coalesce((preview->>'bound')::int,0)>=security.schedule_only_min_rows_v1(provider.id) /* CF-247 s2068 */
    and coalesce((preview->>'bound')::numeric,0)/greatest((preview->>'rows')::numeric,1)>=security.pipeline_num_v1('mapping.schedule_only_min_share',0.3) then
   v_route:='schedule_only_bound_rows';
 elsif v_parent is not null then
   v_route:='scoped_inherited_qualification';  -- CF-247 s2012
 elsif (preview->>'compared')::int=0 or (preview->>'agreement')::numeric<threshold then
   return jsonb_build_object('registered',false,'reason','insufficient same-year fee agreement','preview',preview); end if;
 perform pg_advisory_xact_lock(hashtextextended(provider.id::text||':'||reg.url,0));

 begin
   select s.* into strict src from pipeline.sources s where s.source_type='provider_fee_schedule' and s.provider_id=provider.id and s.url=reg.url for update;
 exception when no_data_found then
   select distinct s.system_id into strict system_id from pipeline.sources s where s.source_type='provider_fee_schedule' and s.metadata->>'decision'='Decision 162' and s.system_id is not null;
   insert into pipeline.sources(source_type,system_id,provider_id,country_id,url,label,trust_rank,status,metadata)
   values('provider_fee_schedule',system_id,provider.id,provider.country_id,reg.url,reg.label,95,'active',jsonb_build_object(
     'provider_cricos',reg.provider_cricos,'schedule_key',reg.schedule_key,'scope_codes',reg.codes,'decision','Decision 162',
     'facts',jsonb_build_array('international_fee'),'course_identity','exact CRICOS course code within the provider'))
   returning * into src;
 end;
 if src.status<>'active' then raise exception 'Recorded source is held'; end if;
 begin
   select q.* into strict qual from pipeline.course_fact_source_qualifications q where q.source_id=src.id for update;
   if qual.qualification_status<>'qualified' or not('international_fee'=any(qual.admitted_domains)) or qual.provider_cricos is distinct from reg.provider_cricos then
     raise exception 'Existing source qualification requires review'; end if;
   -- s1842 (COORD-20261208-455): the preview just computed is kept on the existing qualification, so the fee schedule route can read it
   update pipeline.course_fact_source_qualifications q
      set metadata = (coalesce(q.metadata, '{}'::jsonb) - 'inherited_from') || case when v_parent is not null then jsonb_build_object('inherited_from', v_parent) else '{}'::jsonb end  -- CF-247 s2012
                     || jsonb_build_object('preview', preview, 'route', v_route, 'schedule_key', p_schedule,
                     'evidence_id', artifact.id, 'sha256', p_sha256, 'preview_written_at', now())
    where q.id = qual.id;
   insert into pipeline.admin_control_events(area,action,target,detail) values('sources','fee_schedule_preview_refresh','pipeline.sources:'||src.id,
     jsonb_build_object('schedule',p_schedule,'evidence_id',artifact.id,'sha256',p_sha256,'qualification_id',qual.id,'preview',preview,'route',v_route,
       'before',jsonb_build_object('preview',qual.metadata->'preview','route',qual.metadata->'route')));
   return jsonb_build_object('registered',true,'existing',true,'source_id',src.id,'qualification_id',qual.id,'preview',preview,'preview_written',true);
 exception when no_data_found then
   insert into pipeline.course_fact_source_qualifications(country_id,source_id,source_key,authority_name,source_class,provider_cricos,
     mapping_strategy,evidence_strategy,qualification_status,admitted_domains,notes,metadata)
   values(provider.country_id,src.id,'fee_schedule_'||src.id,provider.canonical_name,'provider_first_party',reg.provider_cricos,
     'Exact CRICOS course code within the provider','Retained schedule bytes and same-year basis-aware fee preview','qualified',
     array['international_fee'],'Decision 162, C77 basis-aware registration',jsonb_build_object('gate','Decision-162-fee-schedule','identity_authority',false,
     'apply_admitted',true,'search_admitted',false,'scope_codes',reg.codes,'schedule_key',p_schedule,'evidence_id',artifact.id,'sha256',p_sha256,'preview',preview,'route',v_route))
   returning * into qual;
 end;
 insert into pipeline.admin_control_events(area,action,target,detail) values('sources','fee_schedule_source_register','pipeline.sources:'||src.id,
   jsonb_build_object('schedule',p_schedule,'evidence_id',artifact.id,'sha256',p_sha256,'qualification_id',qual.id,'preview',preview));
 return jsonb_build_object('registered',true,'existing',false,'source_id',src.id,'qualification_id',qual.id,'preview',preview);
end $function$;

-- (7) The verified apply
CREATE OR REPLACE FUNCTION public.svc_fee_schedule_apply_verified_v1(p_provider_cricos text, p_fee_year integer, p_schedule text, p_evidence_id uuid, p_sha256 text, p_year_context text, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  reg pipeline.fee_schedule_registrations;
  retained pipeline.evidence_artifacts;
  fee_source pipeline.sources;
  native_result jsonb;
  eligible jsonb;
  written jsonb;
  courses uuid[];
  v_hdr_ok boolean := false;
  v_companion jsonb;  -- CF-247 s2208
  v_comp_id text; v_comp_sha text;  -- CF-247 s2208 release 288 section 3 (ii): the companion copy the reader checked
  v_rules_digest text;  -- CF-247 s2042
  v_read jsonb;  -- CF-247 s2197 release 332 §2: the read that produced these rows (route, operation, build, rule digest, stored copy)
  v_search_gate jsonb;  -- CF-247 s2066 Engine-FeeScheduleOpenSearchGate
  v_scope jsonb;  -- CF-247 s2024  -- v7.2 close item 3: the list's declared currency header is printed and names the currency
  v_bound jsonb;  -- CF-247 s2169 Engine-EvidenceRefresh: every bound, quoted, unlocked, in-scope row of this read
  v_basis text; v_refresh jsonb; v_refresh_problem text; v_moved jsonb; v_old uuid[]; v_closed integer := 0;  -- CF-247 s2169
  v_total boolean := false; v_group_held jsonb := '[]'::jsonb; v_group_rows jsonb; v_chk jsonb; v_x jsonb; v_cids uuid[]; v_list_text text;  -- CF-247 s2238 FeeSchedule-GroupRow
begin
  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  select * into strict reg from pipeline.fee_schedule_registrations r
  where (r.schedule_key,r.fee_year,r.provider_cricos)=(p_schedule,p_fee_year,p_provider_cricos)
    and r.state='active' and not r.capture_only
    -- CF-247 s2021: an annual list as before; a first-year list only with basis and period both first_year
    and ((r.basis in ('annual','indicative_annual') and security.fee_schedule_period_v1(r) is distinct from 'first_year')
         or (r.basis = 'first_year' and security.fee_schedule_period_v1(r) = 'first_year')
         -- CF-247 s2238: a whole-course total list (basis of the total family, its period the course), read by its group rows only
         or (security.fee_basis_family_v1(r.basis) = 'total' and security.fee_schedule_period_v1(r) = 'course')) for share;
  if p_sha256 !~ '^[0-9a-f]{64}$' or nullif(p_year_context,'') is null
    or not (replace(p_year_context,'_',' ') ~* '\minternational\M' and replace(p_year_context,'_',' ') ~* '\m(tuition|fees?)\M'  -- CF-247 s2207 release 286 section 2: an underscore separates words, as the reader reads it
      and replace(p_year_context,'_',' ') ~ ('\m'||p_fee_year||'\M'))
    or jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'D-4: missing retained year, scope or parsed schedule rows';
  end if;

  -- The existing writer selects by provider CRICOS. Require that its qualified source is unique and exactly this URL.
  -- PR-A A9: the provider's own qualified list at the registration's address (a provider may register several lists)
  select s.* into strict fee_source from pipeline.sources s
  where s.source_type='provider_fee_schedule' and s.url=reg.url
    and s.provider_id in (select pr.provider_id from catalogue.provider_registrations pr where pr.status='active'
      and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)))
    and exists(select from pipeline.course_fact_source_qualifications q where q.source_id=s.id
      and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));
  if fee_source.status<>'active' or fee_source.url is distinct from reg.url
    or security.provider_page_host_v1(fee_source.provider_id,reg.url) is distinct from 'own' then
    raise exception 'D-4: fee service source differs from the official registered URL';
  end if;
  -- CF-247 s2021: a first-year list: the effective fees.period_patterns for first_year (read now) must match the proved table heading
  if reg.basis = 'first_year' and not exists (
      select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(fee_source.provider_id, 'fees', 'period_patterns', null)) = 'array'
                                                 then security.reader_rule_v1(fee_source.provider_id, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
       where btrim(split_part(e, '=', 1)) = 'first_year' and btrim(substr(e, strpos(e, '=') + 1)) <> ''
         and p_year_context ~* btrim(substr(e, strpos(e, '=') + 1))) then
    return jsonb_build_object('applied',0,'reason','FIRST_YEAR_PERIOD_UNPROVED');
  end if;
  -- CF-247 s2238: a whole-course total list: the effective fees.period_patterns entry for course (read now) must match the proved table heading
  v_total := security.fee_basis_family_v1(reg.basis) = 'total';
  if v_total and not exists (
      select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(fee_source.provider_id, 'fees', 'period_patterns', null)) = 'array'
                                                 then security.reader_rule_v1(fee_source.provider_id, 'fees', 'period_patterns', null) else '[]'::jsonb end) e
       where btrim(split_part(e, '=', 1)) = 'course' and btrim(substr(e, strpos(e, '=') + 1)) <> ''
         and p_year_context ~* btrim(substr(e, strpos(e, '=') + 1))) then
    return jsonb_build_object('applied',0,'reason','COURSE_PERIOD_UNPROVED');
  end if;
  -- CF-247 s2042: the fee-schedule Acceptance Rules the rows were read under must be the current ones (one digest on every row)
  select min(x->>'rules_digest') into v_rules_digest from jsonb_array_elements(p_rows) x
   having count(distinct x->>'rules_digest') = 1 and count(x->>'rules_digest') = count(*);
  if v_rules_digest is null then return jsonb_build_object('applied',0,'reason','FEE_RULES_DIGEST_MISSING'); end if;
  if v_rules_digest is distinct from security.fee_schedule_rules_digest_v1(fee_source.provider_id) then
    return jsonb_build_object('applied',0,'reason','FEE_RULES_CHANGED_SINCE_READ','rules_digest',v_rules_digest);
  end if;
  -- CF-247 s2197 Untether-Cutover (COORD-S1 release 332 §2): a read that names itself (row key read_route) names one read for every row, with
  -- its route, operation, build and rule digest, and the stored copy it read, which must be the copy this apply cites. It is kept on every
  -- receipt (detail.read), so the rollback and the audit can tell which build wrote a value. One that is incomplete or differs refuses the list.
  if exists (select 1 from jsonb_array_elements(p_rows) x where x ? 'read_route') then
    select (array_agg(x->'read_route'))[1] into v_read from jsonb_array_elements(p_rows) x  -- jsonb has no min(); every row's read is equal here
     having count(distinct x->'read_route') = 1 and count(x->'read_route') = count(*);
    if v_read is null or jsonb_typeof(v_read) <> 'object' or coalesce(v_read->>'route','') not in ('old','core')
       or coalesce(btrim(v_read->>'operation'),'') = '' or coalesce(btrim(v_read->>'build'),'') = '' or coalesce(btrim(v_read->>'rule_digest'),'') = ''
       or (v_read->>'evidence_id') is distinct from p_evidence_id::text or lower(v_read->>'sha256') is distinct from lower(p_sha256) then
      return jsonb_build_object('applied',0,'reason','FEE_READ_ROUTE_INCOMPLETE');
    end if;
  end if;
  select * into strict retained from pipeline.evidence_artifacts e where e.id=p_evidence_id
    and e.content_hash=p_sha256 and e.storage_path is not null and e.source_url=reg.url
    and (e.entity_id=fee_source.provider_id or e.metadata->>'provider_id'=fee_source.provider_id::text
         or (e.entity_id is null and coalesce(e.metadata->>'provider_id','')='' and security.provider_page_host_v1(fee_source.provider_id,e.source_url)='own'));  -- s1993
  -- CF-247 s2238 FeeSchedule-GroupRow (COORD-S1 release 416 §1): a whole-course total list carries group rows only, and a group row only such a list.
  -- Each group row is proved for its one course (security.fee_schedule_group_row_check_v1: the course is configured for that row, the quote is the
  -- printed row with the amount in its column, the column is configured for the course's registered length, and the course's own bound page prints
  -- that group and no other). A row that fails is held with its reason and never written; the proof rides on the row to its receipt.
  if v_total and exists (select 1 from jsonb_array_elements(p_rows) x where coalesce(x->>'group_row', '') = '') then
    return jsonb_build_object('applied',0,'reason','TOTAL_LIST_GROUP_ROWS_ONLY');
  end if;
  if not v_total and exists (select 1 from jsonb_array_elements(p_rows) x where x ? 'group_row' or x ? 'group_proof') then
    return jsonb_build_object('applied',0,'reason','GROUP_ROWS_NEED_TOTAL_LIST');
  end if;
  if v_total then
    -- the list's own stored copy as read (its page text reading of these bytes): the printed row and column header must be on it
    select r.output->>'text' into v_list_text from pipeline.reader_job_results r
     where r.evidence_id = retained.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = p_sha256
       and coalesce(r.output->>'text_truncated', 'false') <> 'true' order by r.recorded_at desc limit 1;
    v_group_rows := '[]'::jsonb;
    for v_x in select x from jsonb_array_elements(p_rows) x loop
      select array_agg(distinct c.id) into v_cids from catalogue.course_registrations cr
        join catalogue.courses c on c.id = cr.course_id and c.lifecycle_status = 'active' and c.provider_id = fee_source.provider_id
       where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(btrim(coalesce(v_x->>'course_cricos', '')));
      if coalesce(cardinality(v_cids), 0) <> 1 then
        v_group_held := v_group_held || jsonb_build_array(jsonb_build_object('code', v_x->>'course_cricos', 'reason', 'NOT_ONE_ACTIVE_COURSE')); continue;
      end if;
      v_chk := security.fee_schedule_group_row_check_v1(fee_source.provider_id, v_cids[1], v_x - 'group_proof', v_list_text);
      if v_chk->>'reason' is not null then
        v_group_held := v_group_held || jsonb_build_array(jsonb_build_object('code', v_x->>'course_cricos', 'course_id', v_cids[1], 'reason', v_chk->>'reason')
                                                          || coalesce(v_chk->'detail', '{}'::jsonb)); continue;
      end if;
      v_group_rows := v_group_rows || jsonb_build_array((v_x - 'group_proof') || jsonb_build_object('group_proof', v_chk->'proof'));
    end loop;
    if jsonb_array_length(v_group_rows) = 0 then return jsonb_build_object('applied',0,'reason','GROUP_ROWS_ALL_HELD','group_held',v_group_held); end if;
    p_rows := v_group_rows;
  end if;
  if not exists(select from pipeline.course_fact_source_qualifications q where q.source_id=fee_source.id
    and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains)
    and (
      (q.metadata->>'sha256'=p_sha256 and q.metadata->>'evidence_id'=retained.id::text
        and q.metadata->>'schedule_key'=p_schedule)
      or exists(select from pipeline.brain_fee_schedule_work w join pipeline.gap_register g on g.id=w.gap_id
        where g.state='open' and (w.provider_id,w.schedule_key,w.evidence_id,w.sha256)
          =(fee_source.provider_id,p_schedule,retained.id,p_sha256)
          and w.preview is not null and w.year_context=p_year_context
          and w.registration->'registered'='true'::jsonb and w.registration->>'qualification_id'=q.id::text)
    )) then
    return jsonb_build_object('applied',0,'reason','EXACT_SCHEDULE_QUALIFICATION_MISSING');
  end if;
  if security.pilot_write_validator_md5_v1() is distinct from (select q.validator_md5
      from pipeline.pilot_write_validator_qualifications q where q.verdict='pass' order by q.id desc limit 1) then
    return jsonb_build_object('applied',0,'reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  -- CF-247 s2024 Engine-AuthorisedKeyScope: a restricted registration applies only listed keys under its current scope (never unrestricted)
  if reg.authorised_scope_required then
    v_scope := security.authorised_key_scope_check_v1(fee_source.provider_id, 'fees', 'fee_schedule:' || reg.schedule_key, retained.id, p_sha256);
    if v_scope->>'problem' is not null then return jsonb_build_object('applied',0,'reason',v_scope->>'problem'); end if;
  end if;
  perform pg_advisory_xact_lock(security.course_fee_writer_key_v1(fee_source.provider_id));

  -- v7.2 close item 3: a registration that declares bare amounts under a currency header reads a row's amount without "$" only when every row carries
  -- the header the reader found printed on the same stored document (amount_header), equal to the declared one, and it names the currency by the
  -- provider's reader rule fees.schedule_currency_header_patterns and names no foreign currency code
  v_hdr_ok := coalesce(reg.bare_amounts, false) and reg.amount_header_quote is not null
    and coalesce(security.fee_schedule_header_currency_ok_v1(fee_source.provider_id, reg.amount_header_quote,
          (select min(x->>'amount_header') from jsonb_array_elements(p_rows) x
            having count(distinct x->>'amount_header') = 1 and count(x->>'amount_header') = count(*))), false);
  with scoped as (  -- s1990: the codes other active registrations of this list and year list (each with its stated period)
    select coalesce(array_agg(distinct upper(btrim(k))), '{}'::text[]) codes
      from pipeline.fee_schedule_registrations o cross join lateral unnest(coalesce(o.codes, '{}'::text[])) k
     where o.schedule_key <> reg.schedule_key and o.state = 'active' and o.url = reg.url and o.fee_year = reg.fee_year
  ), inputs as (
    select x.course_cricos,x.title,x.amount,x.quote,
      x.amount printed_amount,  -- PR-A A5: the amount is the printed one (never converted)
      x.group_proof  -- CF-247 s2238: the proved group row (null for every other list)
    from jsonb_to_recordset(p_rows) x(course_cricos text,title text,amount numeric,quote text,group_proof jsonb) cross join scoped
    where x.course_cricos ~ '^[0-9]{6}[0-9A-Z]$' and x.amount>0 and x.amount<'Infinity'::numeric
      and (coalesce(cardinality(reg.codes),0)=0 or x.course_cricos=any(reg.codes))
      and not (coalesce(cardinality(reg.codes),0)=0 and x.course_cricos = any (scoped.codes))  -- s1990: that registration's row only
  ), uniquely_bound as (
    select i.course_cricos,i.title,i.amount,i.quote,i.printed_amount,(array_agg(distinct c.id))[1] course_id,i.group_proof
    from inputs i join catalogue.course_registrations cr
      on lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=i.course_cricos
    join catalogue.courses c on c.id=cr.course_id and c.lifecycle_status='active' and c.provider_id=fee_source.provider_id
    group by i.course_cricos,i.title,i.amount,i.quote,i.printed_amount,i.group_proof having count(distinct c.id)=1
  ), title_bound as (  -- s1990: a row with a blank CRICOS column binds by its exact title, unique among the university's active courses
    select ''::text course_cricos,x.title,x.amount,x.quote,x.amount printed_amount,(array_agg(c.id))[1] course_id,null::jsonb group_proof
    from jsonb_to_recordset(p_rows) x(course_cricos text,title text,amount numeric,quote text)
    join catalogue.courses c on c.provider_id=fee_source.provider_id and c.lifecycle_status='active'
      and lower(regexp_replace(c.canonical_title,'[^[:alnum:]]','','g'))=lower(regexp_replace(coalesce(x.title,''),'[^[:alnum:]]','','g'))
    where nullif(btrim(coalesce(x.course_cricos,'')),'') is null and length(lower(regexp_replace(coalesce(x.title,''),'[^[:alnum:]]','','g')))>=8
      and x.amount>0 and x.amount<'Infinity'::numeric and coalesce(x.quote,'') !~ '\m[0-9]{6}[0-9A-Z]\M'
      and not v_total  -- CF-247 s2238: a total list binds by its configured codes only
    group by x.title,x.amount,x.quote having count(*)=1
  ), title_scoped as (  -- s1990: the registration's code list, or for a general registration none another registration of the list lists
    select t.* from title_bound t cross join scoped
     where (coalesce(cardinality(reg.codes),0)=0
            and not exists (select from catalogue.course_registrations cr where cr.course_id=t.course_id and lower(cr.scheme)='cricos'
                             and upper(btrim(cr.registration_code)) = any (scoped.codes)))
        or exists (select from catalogue.course_registrations cr where cr.course_id=t.course_id and lower(cr.scheme)='cricos'
                    and upper(btrim(cr.registration_code)) = any (reg.codes))
  ), bound as (select * from uniquely_bound union all select * from title_scoped)
  select jsonb_agg(to_jsonb(x) order by x.course_cricos, x.title) into v_bound  -- CF-247 s2169: the bound rows first; eligible below
  from bound x
  where (x.course_cricos = '' or x.quote ~ ('\m'||x.course_cricos||'\M') or (v_total and x.group_proof is not null)) and (replace(x.quote,',','') ~  -- CF-247 s2238: a group row's code is its configuration, proved above
    ('[$][[:space:]]*'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))
    -- v7.2 close item 3: a bare amount standing alone, under the declared and printed currency header
    or (v_hdr_ok and replace(x.quote,',','') ~ ('(^|[^0-9.])'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))))
    and not exists(select from pipeline.manual_locks l where l.entity='course' and l.entity_id=x.course_id
      and l.field in ('fee','fees','tuition','course_fees'))
    and (v_scope is null or x.course_id::text in (select jsonb_array_elements_text(v_scope->'keys')))  /* CF-247 s2024: OUT_OF_AUTHORISED_SCOPE rows are never written */;
  -- CF-247 s2169: written, as before, only where the course has no active fee of this year or a later one
  select jsonb_agg(b.x order by b.x->>'course_cricos', b.x->>'title') into eligible from jsonb_array_elements(coalesce(v_bound, '[]'::jsonb)) b(x)
   where not exists(select from catalogue.course_fees f where f.course_id=(b.x->>'course_id')::uuid and f.status='active'
      and f.fee_type='provider_current_tuition' and f.audience='international' and f.fee_year>=p_fee_year);

  -- CF-247 s2208 FeeSchedule-AudienceCompanion (release 261 section 2; release 288 section 3 (ii)): when the read proved the audience by the
  -- registration's companion line (the year context's first line is that line), or any row says it did, every row carries the companion copy the
  -- reader checked: its evidence id and sha-256, one pair for the whole read. That copy is cited, never a fresh lookup: it must still be the copy the
  -- registration names, still held, with the same bytes; otherwise nothing is written and the reason is named. It proves the audience only.
  if (reg.audience_companion is not null and split_part(p_year_context, E'\n', 1) = reg.audience_companion->>'quote')
     or exists (select from jsonb_array_elements(p_rows) x where x ? 'companion_evidence_id' or x ? 'companion_sha256') then
    select min(x->>'companion_evidence_id'), min(x->>'companion_sha256') into v_comp_id, v_comp_sha from jsonb_array_elements(p_rows) x
     having count(distinct x->>'companion_evidence_id') = 1 and count(distinct x->>'companion_sha256') = 1
        and count(x->>'companion_evidence_id') = count(*) and count(x->>'companion_sha256') = count(*);
    if v_comp_id is null or v_comp_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or coalesce(v_comp_sha, '') !~ '^[0-9a-f]{64}$' then
      return jsonb_build_object('applied',0,'reason','AUDIENCE_COMPANION_NOT_FROM_READING');
    end if;
    if reg.audience_companion is null or lower(reg.audience_companion->>'evidence_id') is distinct from lower(v_comp_id)
       or split_part(p_year_context, E'\n', 1) is distinct from reg.audience_companion->>'quote' then
      return jsonb_build_object('applied',0,'reason','AUDIENCE_COMPANION_CHANGED_SINCE_READ','companion_evidence_id',v_comp_id);
    end if;
    select jsonb_build_object('evidence_id', e.id, 'quote', reg.audience_companion->>'quote', 'url', e.source_url, 'sha256', e.content_hash,
                              'storage_path', e.storage_path, 'proves', 'audience', 'from', 'reading')
      into v_companion from pipeline.evidence_artifacts e where e.id = v_comp_id::uuid and e.valid_to is null;
    if v_companion is null then raise exception 'AUDIENCE_COMPANION_COPY_GONE: the companion copy named by the registration is not held' using errcode = '22023'; end if;
    if v_companion->>'sha256' is distinct from v_comp_sha then
      return jsonb_build_object('applied',0,'reason','AUDIENCE_COMPANION_COPY_CHANGED','companion_evidence_id',v_comp_id);
    end if;
  end if;

  -- CF-247 s2169 Engine-EvidenceRefresh (COORD-S1 release 159 item 3, release 158 item 4): a course whose active fee of this year already holds the
  -- value this newer stored copy of the same registered address prints (same amount, the basis this route writes, AUD, international) keeps its
  -- value and moves its evidence to this copy; the evidence links follow through the existing trigger. Only when the copy reads back (its stored
  -- object is present), is in the registration's own form, and no held fees golden page covers the university; a course listed with two amounts,
  -- a governed write without the course's claim, or a fee whose copy is not an older one of this address is not moved. Its own receipt
  -- (evidence_refresh_v1, fill false), never a pilot_write_v1 fill. An older copy left backing nothing is closed (valid_to), never deleted.
  v_basis := case when security.fee_basis_family_v1(coalesce(security.fee_schedule_period_v1(reg),'year'))='annual' then 'annual'
    else security.fee_basis_family_v1(security.fee_schedule_period_v1(reg)) end;  -- the basis family security.svc_fee_schedule_apply writes (s2021, s2206)
  v_refresh_problem := coalesce(security.evidence_object_readback_v1(retained.id),
    case when retained.valid_to is not null then 'EVIDENCE_CLOSED' end,  -- CF-247 s2170 (release 163 §5): a closed copy is never chosen
    case when not security.fee_schedule_copy_form_ok_v1(reg.format, retained.mime_type) then 'EVIDENCE_FORM_NOT_REGISTERED' end,
    case when exists (select from pipeline.module_golden_pages g where g.retired_at is null and g.module = 'fees' and g.held
                       and g.provider_id = fee_source.provider_id) then 'GOLDEN_PAGE_HOLD' end);
  if v_refresh_problem is null then
    with one_amount as (
      select (b.x->>'course_id')::uuid course_id, min((b.x->>'printed_amount')::numeric) amount, min(b.x->>'quote') quote
        from jsonb_array_elements(coalesce(v_bound, '[]'::jsonb)) b(x)
       group by 1 having count(distinct (b.x->>'printed_amount')::numeric) = 1
    ), cand as (
      select distinct on (f.id) f.id, f.evidence_id old_evidence, o.quote
        from one_amount o
        join catalogue.course_fees f on f.course_id = o.course_id and f.status = 'active' and f.fee_type = 'provider_current_tuition'
         and f.audience = 'international' and f.currency_code = 'AUD' and f.fee_year = p_fee_year and f.amount = o.amount and security.fee_basis_family_v1(f.basis) = security.fee_basis_family_v1(v_basis)  -- CF-247 s2206: either label of the family
         and f.evidence_id <> retained.id
        join pipeline.evidence_artifacts oe on oe.id = f.evidence_id and oe.source_url = reg.url and oe.captured_at < retained.captured_at
       where coalesce(current_setting('mdg.governed', true), '') <> 'on'
          or coalesce(nullif(current_setting('mdg.claims', true), '')::jsonb ? security.mdg_fence_key_v1(f.course_id, 'fees'), false)
       order by f.id
    ), moved as (
      update catalogue.course_fees f set evidence_id = retained.id, updated_at = now()
        from cand where f.id = cand.id and f.evidence_id = cand.old_evidence
      returning f.id, f.course_id, f.source_id, f.amount, f.fee_year, f.basis, cand.old_evidence, cand.quote
    ), receipts as (
      insert into pipeline.admin_control_events(area, action, target, detail)
      select 'fees', 'evidence_refresh_v1', m.id::text, jsonb_build_object('contract', 'evidence_refresh_v1', 'by', 'D74', 'method', 'schedule_verified',
        'table', 'catalogue.course_fees', 'row_id', m.id, 'provider_id', fee_source.provider_id, 'course_id', m.course_id, 'source_id', m.source_id,
        'schedule_source_id', fee_source.id, 'schedule', p_schedule, 'write', 'evidence_refresh', 'fill', false, 'value_changed', false,
        'quote', m.quote, 'year_context', p_year_context, 'rules_digest', v_rules_digest, 'read', v_read,  -- CF-247 s2197 release 332 §2
        'value', jsonb_build_object('amount', m.amount, 'fee_year', m.fee_year, 'basis', m.basis, 'currency_code', 'AUD', 'audience', 'international'),
        'before', jsonb_build_object('evidence_id', m.old_evidence), 'after', jsonb_build_object('evidence_id', retained.id),
        'evidence', jsonb_build_object('id', retained.id, 'sha256', p_sha256, 'url', reg.url, 'storage_path', retained.storage_path, 'read_back', 'object_present'))
        || case when v_companion is not null then jsonb_build_object('audience_companion', v_companion) else '{}'::jsonb end  -- CF-247 s2208 release 288 section 3 (ii)
        from moved m returning id, (detail#>>'{before,evidence_id}')::uuid old_evidence
    )
    select coalesce(jsonb_agg(r.id order by r.id), '[]'::jsonb), coalesce(array_agg(distinct r.old_evidence), '{}'::uuid[]) into v_moved, v_old from receipts r;
    update pipeline.evidence_artifacts e set valid_to = now(),
           metadata = coalesce(e.metadata, '{}'::jsonb) || jsonb_build_object('closed_by', 'evidence_refresh_v1', 'superseded_by', retained.id)
     where e.id = any (v_old) and e.valid_to is null
       and not exists (select from pipeline.evidence_entity_links l where l.evidence_id = e.id);
    get diagnostics v_closed = row_count;
  end if;
  v_refresh := jsonb_build_object('moved', jsonb_array_length(coalesce(v_moved, '[]'::jsonb)), 'receipts', coalesce(v_moved, '[]'::jsonb), 'closed', v_closed)
    || case when v_refresh_problem is not null then jsonb_build_object('refused', v_refresh_problem) else '{}'::jsonb end;

  if eligible is null then return jsonb_build_object('applied',0,'reason','NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS','evidence_refresh',v_refresh); end if;

  -- CF-247 s2026: the scope bound to the work at preview must still be the current one
  if v_scope is not null then
    if not exists (select from pipeline.brain_fee_schedule_work w where (w.provider_id, w.schedule_key, w.evidence_id, w.sha256) = (fee_source.provider_id, p_schedule, retained.id, p_sha256)
                   and w.authorised_scope->>'id' = v_scope->>'id' and w.authorised_scope->>'digest' = v_scope->>'digest') then
      return jsonb_build_object('applied',0,'reason','AUTHORISED_SCOPE_NOT_BOUND_AT_PREVIEW');
    end if;
    perform set_config('cf.authorised_scope_commit', (v_scope->>'id') || ':' || (v_scope->>'digest'), true);
  end if;
  native_result:=public.svc_fee_schedule_apply(p_provider_cricos,p_fee_year,retained.storage_path,reg.url,p_sha256,p_schedule,eligible);
  perform set_config('cf.authorised_scope_commit', '', true);  -- CF-247 s2026
  with admitted as (
    select distinct on (f.id) f.*,x.quote into_witness,e.storage_path ev_path,x.group_proof grp  -- CF-247 s2209: the cited copy's own stored path; s2238: the group proof
    from jsonb_to_recordset(eligible) x(course_id uuid,amount numeric,quote text,group_proof jsonb)
    join catalogue.course_fees f on f.course_id=x.course_id and f.source_id=fee_source.id and f.amount=x.amount
      and f.fee_year=p_fee_year and f.audience='international' and f.currency_code='AUD'
      and f.fee_type='provider_current_tuition' and f.status='active'
    join pipeline.evidence_artifacts e on e.id=f.evidence_id and e.content_hash=p_sha256
      and e.id=coalesce((native_result->>'evidence_id')::uuid, retained.id) and e.source_url=reg.url  -- CF-247 s2209: the copy the writer cited (same bytes, same address)
    order by f.id,x.quote
  ), receipts as (
    insert into pipeline.admin_control_events(area,action,target,detail)
    select 'fees','pilot_write_v1',f.id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
      'method','schedule_verified','table','catalogue.course_fees','row_id',f.id,'provider_id',fee_source.provider_id,
      'course_id',f.course_id,'source_id',f.source_id,'schedule',p_schedule,'write','insert',
      'quote',f.into_witness,'year_context',p_year_context,'authorised_scope',case when v_scope is not null then jsonb_build_object('id',v_scope->'id','digest',v_scope->>'digest','authority',v_scope->>'authority','config_digest',v_scope->>'config_digest') end,  /* CF-247 s2024 */'amount_header',case when v_hdr_ok then reg.amount_header_quote end,'rules_digest',v_rules_digest,'read',v_read,  -- CF-247 s2042  -- v7.2 close item 3  -- CF-247 s2197 release 332 §2
      'after',jsonb_build_object('course_id',f.course_id,'fee_year',f.fee_year,'audience',f.audience,
        'fee_type',f.fee_type,'amount',f.amount,'basis',f.basis,'currency_code',f.currency_code,
        'status',f.status,'source_id',f.source_id,'evidence_id',f.evidence_id),
      'evidence',jsonb_build_object('id',f.evidence_id,'sha256',p_sha256,'url',reg.url,'storage_path',f.ev_path))
      || case when v_companion is not null then jsonb_build_object('audience_companion', v_companion) else '{}'::jsonb end  -- CF-247 s2208
      || case when f.grp is not null then jsonb_build_object('group', f.grp) else '{}'::jsonb end  -- CF-247 s2238: the group row, its column and length, and the course's own page that prints the group
    from admitted f returning id,(detail->>'course_id')::uuid course_id
  )
  select coalesce(jsonb_agg(r.id order by r.id),'[]'),array_agg(distinct r.course_id) into written,courses from receipts r;
  -- CF-247 s2066 Engine-FeeScheduleOpenSearchGate: the source's search gate opens on its first validated apply, then the written courses refresh
  -- CF-247 s2071 (PC AU53-36): the gate opens after each receipt's validation outcome (trigger fee_schedule_gate_on_validation), not at write time
  if cardinality(courses) > 0 then v_search_gate := jsonb_build_object('outcome', 'after_validation'); end if;
  return jsonb_build_object('applied',jsonb_array_length(written),'receipts',written,'native_result',native_result,'search_gate',v_search_gate,
    'authorised_scope',v_scope,'publication',case when cardinality(courses)>0 then security.gdam_publish_v1(courses,'courses','fees') end,
    'evidence_refresh',v_refresh)  -- CF-247 s2169
    || case when v_total then jsonb_build_object('group_held', v_group_held) else '{}'::jsonb end;  -- CF-247 s2238
end $function$;

do $rb$
declare v_bad text;
begin
  select string_agg(k, ', ') into v_bad from (values
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', 'ce594e93860328e2eeb9b8ee1a517cbf'),
    ('public.svc_fee_schedule_registrations_v2(boolean)', '72f38327de087189a1ea70a1ae7af75a'),
    ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)', '0f7f9a2d524654980cd7b56719a4c914'),
    ('security.fee_schedule_register_v2(uuid,text,integer,text,text,text,text,text,text,text[])', 'bf0752e30ec1da173e83faf5e6220d54'),
    ('security.fee_schedule_period_v1(pipeline.fee_schedule_registrations)', '98a7250dd90cf801cc30d0c42f89f162'),
    ('security.fee_schedule_expected_basis_v1(pipeline.fee_schedule_registrations)', 'e59bf7f8b239ddba752770bf9c5ac65b'),
    ('security.fee_schedule_group_entries_v1(jsonb,text)', 'caefd77d489bfd59fe9da2dd3409ddaa'),
    ('security.fee_schedule_group_pick_v1(uuid,jsonb)', '0ee69e87f76b11e7851ef292e27e822e'),
    ('public.svc_fee_schedule_group_pick_v1(text,jsonb)', '1fc3d74f7c1ef479d33f1a1d6c1a1322'),
    ('security.fee_schedule_group_row_check_v1(uuid,uuid,jsonb,text)', '06e37596d552ab75c61bf4afc54e44be')) v(k, want)
   where (select md5(prosrc) from pg_proc where oid = to_regprocedure(v.k)) is distinct from v.want;
  if v_bad is not null then raise exception 's2238 read-back: not the definition written: %', v_bad; end if;
  -- every list reads and qualifies as before: the registrations answer and every list's rules digest are unchanged (no total list exists)
  if md5(public.svc_fee_schedule_registrations_v2(true)::text) is distinct from current_setting('s2238.regs', true) then
    raise exception 's2238 read-back: the registrations read changed for an existing list'; end if;
  if (select coalesce(string_agg(r.schedule_key || '=' || security.fee_schedule_rules_digest_v1(pr.provider_id), ',' order by r.schedule_key), '')
        from pipeline.fee_schedule_registrations r join catalogue.provider_registrations pr on lower(pr.registration_scheme) = 'cricos' and pr.status = 'active'
         and upper(btrim(pr.registration_code)) = upper(btrim(r.provider_cricos))) is distinct from current_setting('s2238.digest', true) then
    raise exception 's2238 read-back: a list''s fee rules digest changed'; end if;
  if (select count(*) from pipeline.reader_rule_keys where field = 'fees' and rule_key like 'schedule\_group\_%') <> 4 then
    raise exception 's2238 read-back: the four group rule keys are not registered'; end if;
  if exists (select 1 from pipeline.reader_rules where field = 'fees' and rule_key like 'schedule\_group\_%') then
    raise exception 's2238 read-back: a group rule value is set on the day this is applied'; end if;
  if has_function_privilege('anon', 'security.fee_schedule_group_row_check_v1(uuid,uuid,jsonb,text)', 'execute')
     or has_function_privilege('authenticated', 'public.svc_fee_schedule_group_pick_v1(text,jsonb)', 'execute')
     or has_function_privilege('anon', 'public.svc_fee_schedule_group_pick_v1(text,jsonb)', 'execute') then
    raise exception 's2238 read-back: a new function is open to anon or authenticated'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2238.cron', true) then
    raise exception 's2238 read-back: the active cron count moved'; end if;
end $rb$;

-- part: 20261217230660_cf247_s2278_aer_row_note_reference.sql
-- CF-247 s2278 AER-RowNoteReference (approved by COORD-S1, releases 253 §2 and 450 §4; author lane S1-Build-3; S1-Build numbers, merges and deploys, with the second reader build of the day).
-- Generic engine: no country, university, address, label, word or mark.
--   Some by-country entry tables print no mark in a cell but point at a note under the table ("See Note B"). The reader container now gives that row the note's own printed words, from the
--   same document, by the exact label: no number, scale none, the row keeps its own line as its quote and the note's line is kept beside it. A note a person has read as "not accepted" gives
--   no row. A missing, doubled, unread, too long or number-printing note is held by name. It works only for a mapping with notes.
--   This migration: security.aer_table_mapping_save_v1 accepts and checks notes. No mapping is saved here. Until the reader build that carries it is live, the container reads such a
--   mapping as before (the cell gives no row).
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: security.aer_table_mapping_save_v1 (one block added in place; every other line is the definition of s2272)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2278-aer-row-note-reference-contract.spec.mjs; rolled-back database test supabase/tests/s2278_aer_row_note_reference.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure) is distinct from 'bca88507094264262b3a529bca0abc43' then
    raise exception 's2278 pre-flight: security.aer_table_mapping_save_v1 is not the definition of s2272 this change edits'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure); a text; b text;
begin
  a := $a$  if v_shape = 'label_by_level' and jsonb_typeof(p_mapping->'levels') is distinct from 'array' then raise exception 'INVALID_INPUT: label_by_level needs levels'; end if;$a$;
  b := $b$  -- s2278 AER-RowNoteReference: notes (pdf_rows, one column per level): the words of a cell that only points at a note, the labels as printed, the whole notes a person has read as a
  -- condition (shown) or as not accepted (refused), and the lines that end the last note (stop), as aer-table-map.ts aerTableMappingProblem
  if p_mapping ? 'notes' then
    if v_shape is distinct from 'pdf_rows' or jsonb_typeof(p_mapping->'notes') is distinct from 'object' or p_mapping ? 'level_header' or coalesce(btrim(p_mapping->>'qualification_header'), '') = '' then
      raise exception 'INVALID_INPUT: notes is for pdf_rows with qualification_header and no level_header'; end if;
    if jsonb_typeof(p_mapping->'notes'->'pointer') is distinct from 'string' or length(p_mapping->'notes'->>'pointer') > 120  -- fixed: mapping shape bounds (as aer-table-map.ts)
        or length(p_mapping->'notes'->>'pointer') - length(replace(p_mapping->'notes'->>'pointer', '{label}', '')) <> length('{label}') then
      raise exception 'INVALID_INPUT: notes.pointer is the words of a pointing cell with {label} once'; end if;
    if exists (select 1 from jsonb_each(p_mapping->'notes') x where x.key not in ('pointer', 'labels', 'shown', 'refused', 'stop')
                  or (x.key <> 'pointer' and (jsonb_typeof(x.value) is distinct from 'array'
                      or jsonb_array_length(case when jsonb_typeof(x.value) = 'array' then x.value else '[]'::jsonb end) not between 1 and 20
                      or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(x.value) = 'array' then x.value else '[]'::jsonb end) y
                                  where jsonb_typeof(y) <> 'string' or btrim(y #>> '{}') = '' or length(y #>> '{}') > case x.key when 'labels' then 40 when 'stop' then 120 else 1000 end)))) then
      raise exception 'INVALID_INPUT: notes.labels, shown, refused and stop are lists of 1 to 20 texts'; end if;
    if not p_mapping->'notes' ? 'labels' or not (p_mapping->'notes' ? 'shown' or p_mapping->'notes' ? 'refused') then
      raise exception 'INVALID_INPUT: notes needs labels, and shown or refused: the whole notes a person has read'; end if;
    if (select count(*) <> count(distinct btrim(y)) from jsonb_array_elements_text(p_mapping->'notes'->'labels') y)
        or exists (select 1 from jsonb_array_elements_text(coalesce(p_mapping->'notes'->'shown', '[]'::jsonb)) s join jsonb_array_elements_text(coalesce(p_mapping->'notes'->'refused', '[]'::jsonb)) r
                    on lower(btrim(regexp_replace(s, '\s+', ' ', 'g'))) = lower(btrim(regexp_replace(r, '\s+', ' ', 'g')))) then
      raise exception 'INVALID_INPUT: each label is named once, and a note is shown or refused, not both'; end if;
  end if;
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2278: the statement to put the block before is not found exactly once'; end if;
  execute replace(d, a, b || a);
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure) is distinct from 'd5875fddac0a690295f47274295da08e' then
    raise exception 's2278 read-back: security.aer_table_mapping_save_v1 is not the definition of this change'; end if;
end $post$;

-- part: 20261217230701_cf247_s2288_fee_schedule_own_code_tie.sql
-- CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (approved by COORD-S1, release 476 §1; author lane S1-Build-3). Stands on s2225 (row code own_code) and s2238 (the verified apply).
-- Generic engine: no country, university, address, course, code, word or amount.
--   A university may print its fee list with its own course codes only. s2225 reads such rows; nothing tied an own code to a course, so nothing could be written from them. Now a row belongs
--   to a course when that course's bound page, on the university's own host, prints the own code and the course's own registry code as one pair. Pages and lists are read in the reader
--   container only (release 484 §2; MANDATE-V743 §2 rule 3); the database checks the signed answers and searches no page or list text:
--   * new rule key fees.schedule_own_code_page_patterns (PostgreSQL patterns; group 1 the own code, group 2 the registry code), registered here with no value;
--   * public.svc_ondemand_submit_v1 carries each university's value in a fields_v1 job (settings.own_code_pairs); it counts in a page's reuse key only where the university has the rule.
--     The container (op-own-code-pair.ts) answers own_pair: the rule it read with, and each pair with its quote and place;
--   * security.fee_schedule_own_code_pairs_v1: the pair of each course's page, from the latest signed reading of the stored copy's own bytes, made with exactly the live rule, its quote standing
--     at its place in the copy's signed text. A page with two different pairs, or a registry code that is not this course's, proves nothing;
--   * security.fee_schedule_own_code_rows_v1: the list's rows with the registry code of the course they are tied to, and the rows held, each with its reason: no pair, two courses for one own
--     code, an own code recorded for another active course, two rows for one own code, or an own code the list does not print exactly once (own_code_prints, counted by the container's
--     fee_schedule_block operation in its signed answer). Never by name;
--   * public.svc_fee_schedule_apply_verified_v1 checks every row again before the write: the read is the container's, of this copy, on the reader's own run ledger with the same build; it
--     keeps the pair and the page on the receipt (detail.own_code).
--   With no such list registered (none today) and no value set, every page and list is read and written exactly as before. Needs the reader image of this build.
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. Spend: none. No live row is changed by this migration.
-- Replaces: public.svc_fee_schedule_apply_verified_v1 as s2238 leaves it (five places), public.svc_ondemand_submit_v1 (three places); edited in place, every other line is that definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2288-fee-schedule-own-code-tie-contract.spec.mjs; rolled-back database test supabase/tests/s2288_fee_schedule_own_code_tie.sql
do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) is distinct from 'ce594e93860328e2eeb9b8ee1a517cbf' then
    raise exception 's2288 pre-flight: public.svc_fee_schedule_apply_verified_v1 is not the s2238 definition this change edits'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure) is distinct from '9b6d2997e3e504806feb82c202bb8a41' then
    raise exception 's2288 pre-flight: public.svc_ondemand_submit_v1 is not the live definition this change edits'; end if;
  if exists (select 1 from pipeline.fee_schedule_registrations r where r.row_code = 'own_code') then raise exception 's2288 pre-flight: a list is already keyed by own code'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('fees', 'schedule_own_code_page_patterns', 'Fee schedule: the own code and the registry code on a course page',
  'For a fee list that prints only the university''s own course codes: patterns over a course page''s text where both codes stand together in their labelled place. The first group is the university''s own code, the second the registry code. A list row is given to a course only when that course''s own bound page prints this pair, and only this one. After a change, read the university''s pages again; until then no page here ties a row.',
  'regex_list', null, 0, 'patterns', 'reader container fields_v1 through public.svc_ondemand_submit_v1; security.fee_schedule_own_code_pairs_v1 (s2288)', true, 651, 'CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (COORD-S1 release 476 §1)')
on conflict do nothing;

create or replace function security.fee_schedule_own_code_pairs_v1(p_provider uuid)
 returns table(course_id uuid, own_code text, registry_code text, proof jsonb)
 language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2288: for each active course of the university, the one pair (own code, registry code) its bound page prints in its labelled place, as the reader container read it (route fields_v1,
-- output own_pair). The page is the course's bound, read page on the university's own host; the reading is the latest signed one of the stored copy's own bytes, made with exactly the live
-- rule; the quote stands at its place in the copy's signed page text. No text is searched here. Two different pairs, a reading problem, or a registry code of another course: no row
declare v_pats jsonb := security.reader_rule_v1(p_provider, 'fees', 'schedule_own_code_page_patterns', null); r record; v_p jsonb; v_txt text;
begin
  if jsonb_typeof(v_pats) is distinct from 'array' or jsonb_array_length(v_pats) = 0 then return; end if;
  for r in select c.id, e.id ev, e.content_hash, e.source_url, t.pair, t.job_id, t.reader_build
             from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' and g.read_status = 'read'
             join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.valid_to is null
             cross join lateral (select z.output->'own_pair' pair, z.job_id, z.reader_build from (select x.output, x.job_id, x.reader_build from pipeline.reader_job_results x
                                   where x.evidence_id = e.id and x.route = 'fields_v1' and x.status = 'ok' and x.evidence_sha256 = e.content_hash order by x.recorded_at desc limit 1) z) t
            where c.provider_id = p_provider and c.lifecycle_status = 'active' and security.provider_page_host_v1(p_provider, e.source_url) = 'own' loop
    if r.pair->'rule' is distinct from v_pats or r.pair ? 'problem' or jsonb_typeof(r.pair->'pairs') is distinct from 'array' or jsonb_array_length(r.pair->'pairs') <> 1 then continue; end if;
    v_p := r.pair->'pairs'->0;
    if coalesce(v_p->>'own_code', '') = '' or coalesce(v_p->>'registry_code', '') = '' or coalesce(v_p->>'quote', '') = '' then continue; end if;
    select x.output->>'text' into v_txt from pipeline.reader_job_results x where x.evidence_id = r.ev and x.route = 'page_text_v1' and x.status = 'ok' and x.evidence_sha256 = r.content_hash
       and coalesce(x.output->>'text_truncated', 'false') <> 'true' order by x.recorded_at desc limit 1;
    if substr(v_txt, (v_p->>'start')::int + 1, (v_p->>'end')::int - (v_p->>'start')::int) is distinct from v_p->>'quote'
       or position(v_p->>'own_code' in upper(v_p->>'quote')) = 0 or position(v_p->>'registry_code' in upper(v_p->>'quote')) = 0 then continue; end if;
    if (select array_agg(distinct c2.id) from catalogue.course_registrations cr join catalogue.courses c2 on c2.id = cr.course_id and c2.provider_id = p_provider and c2.lifecycle_status = 'active'
         where cr.status = 'active' and lower(cr.scheme) = any (security.course_register_schemes_v1(p_provider)) and upper(btrim(cr.registration_code)) = v_p->>'registry_code') is distinct from array[r.id] then continue; end if;
    course_id := r.id; own_code := v_p->>'own_code'; registry_code := v_p->>'registry_code';
    proof := jsonb_build_object('course_id', r.id, 'own_code', v_p->>'own_code', 'registry_code', v_p->>'registry_code', 'quote', v_p->>'quote', 'start', v_p->'start', 'end', v_p->'end',
      'page', jsonb_build_object('evidence_id', r.ev, 'sha256', r.content_hash, 'url', r.source_url, 'reading_job', r.job_id, 'reader_build', r.reader_build));
    return next;
  end loop;
end $function$;
comment on function security.fee_schedule_own_code_pairs_v1(uuid) is
  'CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage: the own code and registry code each course''s own bound page prints as one pair (fees.schedule_own_code_page_patterns), from the container''s signed reading. Reads only.';

create or replace function security.fee_schedule_own_code_rows_v1(p_provider uuid, p_rows jsonb, p_write boolean)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2288: the rows of a list keyed by own code, each with the registry code of the one course it is tied to. The own code stands in own_code, or in course_cricos as the reader hands
-- it on; own_code_prints is the container's own count of that code over the whole list, and must be 1. p_write: the check before the write, where a row already carries its registry code
declare x jsonb; v_own text; v_tied jsonb; v_n int; v_reason text; v_rows jsonb := '[]'::jsonb; v_held jsonb := '[]'::jsonb; v_proofs jsonb := '{}'::jsonb; v_pairs jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then raise exception 'INVALID_INPUT: the rows are an array' using errcode = '22023'; end if;
  if coalesce(jsonb_array_length(security.reader_rule_v1(p_provider, 'fees', 'schedule_own_code_page_patterns', '[]'::jsonb)), 0) = 0 then
    raise exception 'RULE_KEY_MISSING:fees.schedule_own_code_page_patterns' using errcode = '22023'; end if;
  select coalesce(jsonb_agg(p.proof), '[]'::jsonb) into v_pairs from security.fee_schedule_own_code_pairs_v1(p_provider) p;
  for x in select e from jsonb_array_elements(p_rows) with ordinality z(e, o) order by z.o loop
    v_own := upper(btrim(coalesce(nullif(btrim(x->>'own_code'), ''), x->>'course_cricos', ''))); v_reason := null;
    select count(*), (array_agg(p))[1] into v_n, v_tied from jsonb_array_elements(v_pairs) p where p->>'own_code' = v_own;
    if v_own = '' or v_n = 0 then v_reason := 'OWN_CODE_NOT_ON_A_COURSE_PAGE';
    elsif v_n > 1 then v_reason := 'OWN_CODE_ON_TWO_COURSES';
    elsif exists (select 1 from catalogue.course_identifiers ci join catalogue.courses c on c.id = ci.course_id and c.lifecycle_status = 'active' where ci.provider_id = p_provider and c.provider_id = p_provider
                     and upper(btrim(ci.identifier)) = v_own and c.id::text <> v_tied->>'course_id' and ci.scheme in (select cs.scheme from ref.course_code_schemes cs where cs.printed)) then v_reason := 'OWN_CODE_OF_ANOTHER_COURSE';
    elsif (select count(*) from jsonb_array_elements(p_rows) y where upper(btrim(coalesce(nullif(btrim(y->>'own_code'), ''), y->>'course_cricos', ''))) = v_own) <> 1
       or coalesce(x->>'own_code_prints', '') <> '1' then v_reason := 'OWN_CODE_NOT_ON_ONE_LIST_ROW';
    elsif p_write and upper(btrim(coalesce(x->>'course_cricos', ''))) not in (v_tied->>'registry_code', v_own) then v_reason := 'REGISTRY_CODE_DIFFERS';
    elsif p_write and position(v_own in upper(coalesce(x->>'quote', ''))) = 0 then v_reason := 'OWN_CODE_NOT_IN_QUOTE';
    end if;
    if v_reason is not null then v_held := v_held || jsonb_build_array(jsonb_build_object('code', v_own, 'reason', v_reason)); continue; end if;
    v_rows := v_rows || jsonb_build_array(x || jsonb_build_object('course_cricos', v_tied->>'registry_code', 'own_code', v_own));
    v_proofs := v_proofs || jsonb_build_object(v_tied->>'registry_code', v_tied);
  end loop;
  return jsonb_build_object('rows', v_rows, 'held', v_held, 'proofs', v_proofs);
end $function$;
comment on function security.fee_schedule_own_code_rows_v1(uuid, jsonb, boolean) is
  'CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage: ties each row of an own-code fee list to the one course whose own page prints that code beside its registry code; others held with a reason. Reads only.';

create or replace function public.svc_fee_schedule_own_code_rows_v1(p_provider_cricos text, p_rows jsonb)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2288: the fee-schedule-etl entry point of security.fee_schedule_own_code_rows_v1, by the list's provider registry code (one provider only)
declare v_provider uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select min(pr.provider_id::text)::uuid into v_provider from catalogue.provider_registrations pr
   where pr.status = 'active' and lower(pr.registration_scheme) = 'cricos' and upper(btrim(pr.registration_code)) = upper(btrim(coalesce(p_provider_cricos, '')))
  having count(distinct pr.provider_id) = 1;
  if v_provider is null then raise exception 'INVALID_INPUT: no single provider has that registry code' using errcode = '22023'; end if;
  return security.fee_schedule_own_code_rows_v1(v_provider, p_rows, false);
end $function$;
comment on function public.svc_fee_schedule_own_code_rows_v1(text, jsonb) is
  'CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage: service-role entry point of security.fee_schedule_own_code_rows_v1 for fee-schedule-etl (not a consumer API).';

revoke all on function security.fee_schedule_own_code_pairs_v1(uuid), security.fee_schedule_own_code_rows_v1(uuid, jsonb, boolean), public.svc_fee_schedule_own_code_rows_v1(text, jsonb) from public, anon, authenticated;
grant execute on function security.fee_schedule_own_code_pairs_v1(uuid), security.fee_schedule_own_code_rows_v1(uuid, jsonb, boolean), public.svc_fee_schedule_own_code_rows_v1(text, jsonb) to service_role;

do $edit$
declare d text := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure); a text; b text;
begin
  a := $a$  v_total boolean := false; v_group_held$a$;
  b := $b$  v_own boolean := false; v_own_held jsonb := '[]'::jsonb; v_own_proof jsonb := '{}'::jsonb;  -- CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage
  v_total boolean := false; v_group_held$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    p_rows := v_group_rows;
  end if;
$a$;
  b := $b$    p_rows := v_group_rows;
  end if;
  -- CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (COORD-S1 release 476 §1): a list whose rows carry only the university's own course code (row code own_code) gives a row
  -- to the one course whose bound, signed page prints that code and the course's own registry code as one pair; checked again here, on the signed readings, before anything is
  -- written. A row that fails is held with its reason; the proof is kept on the receipt. Every other list: no such row, and nothing changes
  v_own := reg.row_code = 'own_code';
  if not v_own and exists (select 1 from jsonb_array_elements(p_rows) x where x ? 'own_code') then
    return jsonb_build_object('applied',0,'reason','OWN_CODE_ROWS_NEED_OWN_CODE_LIST');
  end if;
  if v_own then
    if v_total or coalesce(cardinality(reg.codes),0) > 0 then return jsonb_build_object('applied',0,'reason','OWN_CODE_LIST_FORM_NOT_BUILT'); end if;
    if exists (select 1 from jsonb_array_elements(p_rows) x where coalesce(btrim(x->>'own_code'),'') = '') then return jsonb_build_object('applied',0,'reason','OWN_CODE_MISSING_ON_ROW'); end if;
    -- the list was read by the container operation, of this copy (checked above), and that run is on the reader's own ledger, answered ok by the same build
    if v_read->>'route' is distinct from 'core' or not exists (select 1 from pipeline.cloudflare_reader_runs k join pipeline.evidence_artifacts ke on ke.id = k.evidence_id and ke.content_hash = p_sha256
         where k.status = 'done' and k.result->>'request_id' = v_read->>'request_id' and k.result->>'verdict' = 'ok' and k.result->>'build' = v_read->>'build') then
      return jsonb_build_object('applied',0,'reason','OWN_CODE_LIST_READ_NOT_ON_LEDGER');
    end if;
    v_chk := security.fee_schedule_own_code_rows_v1(fee_source.provider_id, p_rows, true);
    v_own_held := v_chk->'held'; p_rows := v_chk->'rows'; v_own_proof := v_chk->'proofs';
    if jsonb_array_length(p_rows) = 0 then return jsonb_build_object('applied',0,'reason','OWN_CODE_ROWS_ALL_HELD','own_code_held',v_own_held); end if;
  end if;
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$or (v_total and x.group_proof is not null))$a$;
  b := $b$or (v_total and x.group_proof is not null) or (v_own and v_own_proof ? x.course_cricos))$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    from admitted f returning id,(detail->>'course_id')::uuid course_id
$a$;
  b := $b$      || case when v_own then jsonb_build_object('own_code', (select p.value from jsonb_each(v_own_proof) p where p.value->>'course_id' = f.course_id::text limit 1)) else '{}'::jsonb end  -- CF-247 s2288: the pair on the course's own page
    from admitted f returning id,(detail->>'course_id')::uuid course_id
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    || case when v_total then jsonb_build_object('group_held', v_group_held) else '{}'::jsonb end;$a$;
  b := $b$    || case when v_own then jsonb_build_object('own_code_held', v_own_held) else '{}'::jsonb end  -- CF-247 s2288
    || case when v_total then jsonb_build_object('group_held', v_group_held) else '{}'::jsonb end;$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  a := $a$     where jsonb_typeof(y.lab) = 'array' having count(*) > 0), '{}'::jsonb);
$a$;
  b := $b$     where jsonb_typeof(y.lab) = 'array' having count(*) > 0), '{}'::jsonb);
    -- CF-247 s2288: the same way, the own code and registry code pair rule of each university that has one (fees.schedule_own_code_page_patterns)
    v_settings := v_settings || coalesce((select jsonb_build_object('own_code_pairs', jsonb_object_agg(y.pid::text, y.pat))
      from (select x.pid, security.reader_rule_v1(x.pid, 'fees', 'schedule_own_code_page_patterns', null) pat
              from (select distinct pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid from pipeline.evidence_artifacts e where e.id = any (v_ids)) x where x.pid is not null) y
     where jsonb_typeof(y.pat) = 'array' and jsonb_array_length(y.pat) > 0 having count(*) > 0), '{}'::jsonb);
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$- 'proof_page_text' - 'own_code_labels')$a$;
  b := $b$- 'proof_page_text' - 'own_code_labels' - 'own_code_pairs')$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$then jsonb_build_object('a12_own_code_labels', v_settings->'own_code_labels'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)) else '{}'::jsonb end$a$;
  b := $b$then jsonb_build_object('a12_own_code_labels', v_settings->'own_code_labels'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)) else '{}'::jsonb end
             || case when v_settings->'own_code_pairs' ? (pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)  -- s2288: the same
                     then jsonb_build_object('a12_own_code_pairs', v_settings->'own_code_pairs'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)) else '{}'::jsonb end$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2288: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) is distinct from '3aef36db18052e1c214b7d9aa79c45ae' then
    raise exception 's2288 read-back: public.svc_fee_schedule_apply_verified_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure) is distinct from '47b6854ad01c52f218bf000761b5222d' then
    raise exception 's2288 read-back: public.svc_ondemand_submit_v1 is not the definition of this change'; end if;
  if exists (select 1 from pipeline.reader_rules x where x.field = 'fees' and x.rule_key = 'schedule_own_code_page_patterns') then raise exception 's2288 read-back: the new key holds a value'; end if;
end $post$;
