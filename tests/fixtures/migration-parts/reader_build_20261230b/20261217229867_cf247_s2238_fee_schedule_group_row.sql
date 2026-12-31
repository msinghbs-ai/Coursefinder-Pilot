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
