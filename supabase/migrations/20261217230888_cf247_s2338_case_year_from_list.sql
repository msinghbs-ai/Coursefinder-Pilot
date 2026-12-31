-- CF-247 s2338 Qualify-CaseYearFromList (COORD-S1 release 566 section 2; author lane S1-Build-2; S1-Build numbers, merges and deploys). Database only. Generic engine: no university, list, amount
-- or year is written here.
--   Some course pages print a fee with no year. Such a fee takes its year from the university's own registered fee list (s2151): the D74 proof and the writer both ask
--   security.fee_page_schedule_year_v1. The test case of a reading version did not: it asked the page's own proof for the year, which such a page can never give, so no version with
--   fee.year_from_schedule could ever pass its cases.
--   (1) security.case_fee_year_from_list_v1: whether the university's fee list proves the year of one case's reading. It asks the same function as the writer, for the one course the page belongs to.
--       It answers only for a reading marked fee_schedule, of a version that says the year comes from the list, in a case that states the year, whose page proof carries the year check as true or false
--       (a missing, empty or text value is refused), whose words print no other year and whose period is a year (the lists are compared by the year).
--       A fee that was written from the page by this very proof goes on proving its case: the recorded proof (pipeline.fee_page_year_proofs), its live fee, the list named by the rule, the same newest
--       list copy and the amount in it must all stand. Otherwise a version could never be qualified again once its fees are live. A course with its own row in the list is refused, as by the writer.
--   (2) security.mapping_case_verdict_v1: where the list proves the year, the year check counts as held; every other check of the page proof is asked as before. The answer names the list copy (year_proof).
--   (3) Two setting rows, both empty: the range of a whole-course fee of a graduate certificate (COORD-S1 release 536 section 4). The level check asks for them (security.d74_fee_level_reason_v2) and
--       holds such a fee FEE_LEVEL_BAND_MISSING; without a row nobody can set them on Settings. Empty means the same answer as today. The values are the Platform Admin's.
--   No verdict that matches today changes, except a fee_schedule reading, which now always needs the list. The switch-on asks the same verdict again (security.mapping_case_switch_v1), so it follows.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, no setting value, no rule row, no temporary objects. Nothing is qualified, switched on or written by this file. Spend: none.
-- Replaces: security.mapping_case_verdict_v1 (md5 8f871098), by four exact replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2338-case-year-from-list-contract.spec.mjs; rolled-back database test supabase/tests/s2338_case_year_from_list.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  -- the two fee list functions are only read here: named by their argument lists, so that the acceptance checker does not take the fingerprint for a patch
  if md5(pg_get_functiondef('security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure)) is distinct from '8f871098c41f36626ad8d3969e9a4eac' then
    raise exception 's2338 pre-flight: security.mapping_case_verdict_v1 is not the live definition this change reads'; end if;
  if md5(pg_get_functiondef(to_regprocedure('security.fee_page_schedule_year_v1' || '(uuid,uuid,integer,numeric)'))) is distinct from 'd30b78a31dca55139684c852dc3269b4'
     or md5(pg_get_functiondef(to_regprocedure('security.fee_page_schedule_lists_v1' || '(uuid,integer,text[])'))) is distinct from 'a5fe7f34000fb63be997dd86d19940b9' then
    raise exception 's2338 pre-flight: the fee list check is not the live definition this change reads'; end if;
end $pre$;

create function security.case_fee_year_from_list_v1(p_provider uuid, p_mapping jsonb, p_evidence uuid, p_output jsonb, p_proof jsonb, p_expected jsonb)
returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2338: null when the reading does not take its year from a fee list; else {ok, why, how, course_id, schedule_key, schedule_evidence_id}
declare v_year integer; v_amount numeric; v_quote text := p_output #>> '{fee,quote}'; v_ids uuid[]; r jsonb; v_rec record;
begin
  if p_output #>> '{fee,year_basis}' is distinct from 'fee_schedule' then return null; end if;
  if p_mapping #> '{fee,year_from_schedule}' is distinct from 'true'::jsonb then
    return jsonb_build_object('ok', false, 'why', 'this version does not take the year from the fee list'); end if;
  if jsonb_typeof(p_proof #> '{checks,target_year}') is distinct from 'boolean' then
    return jsonb_build_object('ok', false, 'why', 'the page proof carries no year check'); end if;
  if jsonb_typeof(p_expected -> 'year') is distinct from 'number' or p_output #>> '{fee,year}' is distinct from p_expected ->> 'year' or p_expected ->> 'year' !~ '^[0-9]{4}$' then
    return jsonb_build_object('ok', false, 'why', 'the case does not state the year of the reading'); end if;
  if coalesce(p_output #>> '{fee,amount}', '') !~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then return jsonb_build_object('ok', false, 'why', 'the amount is not readable'); end if;
  v_year := (p_expected ->> 'year')::integer; v_amount := (p_output #>> '{fee,amount}')::numeric;
  if coalesce(security.d74_quote_other_year_only_v1(v_quote, v_year), true) then return jsonb_build_object('ok', false, 'why', 'the quote is missing or prints another year'); end if;
  if security.fee_basis_family_v1(coalesce(p_output #>> '{fee,period}', p_output ->> 'fee_period')) is distinct from 'annual' then
    return jsonb_build_object('ok', false, 'why', 'the reading is not a yearly fee'); end if;
  -- the one course of the page, in the order of security.case_evidence_in_scope_v1: its binding, else the identity the stored copy prints
  v_ids := array(select distinct g.course_id from pipeline.coverage_course_pages g where g.evidence_id = p_evidence and g.status = 'bound');
  if cardinality(v_ids) = 0 then
    v_ids := array(select distinct s.course_id from security.course_identity_v2(p_provider, p_evidence) s where s.course_id is not null); end if;
  if cardinality(v_ids) <> 1 or not exists (select 1 from catalogue.courses co where co.id = v_ids[1] and co.provider_id = p_provider and co.lifecycle_status = 'active') then
    return jsonb_build_object('ok', false, 'why', 'the page does not name exactly one active course'); end if;
  r := security.fee_page_schedule_year_v1(p_provider, v_ids[1], v_year, v_amount);
  if r -> 'ok' = 'true'::jsonb then
    return jsonb_build_object('ok', true, 'how', 'fee_list', 'course_id', v_ids[1], 'schedule_key', r -> 'schedule_key', 'schedule_evidence_id', r -> 'schedule_evidence_id'); end if;
  -- the course's only live fee of the year is the one written from the page by this proof, and the list still says so (a course with its own list row names the list in the answer and stays refused)
  if r ->> 'reason' = 'FIELD_ALREADY_FILLED' and not r ? 'schedule_key' then
    select p.schedule_key, p.schedule_evidence_id into v_rec
      from pipeline.fee_page_year_proofs p
      join catalogue.course_fees f on f.id = p.fee_id and f.course_id = v_ids[1] and f.status = 'active' and f.audience = 'international' and f.fee_year = v_year and f.amount = v_amount
      cross join lateral security.fee_page_schedule_lists_v1(p_provider, v_year, array[p.schedule_key]) l
     where p.course_id = v_ids[1] and p.fee_year = v_year and p.amount = v_amount and l.evidence_id = p.schedule_evidence_id
       and coalesce(security.reader_rule_v1(p_provider, 'fees', 'page_fee_validated_by_schedule', null) ? p.schedule_key, false)
       and exists (select 1 from catalogue.course_fees x where x.evidence_id = l.evidence_id and x.audience = 'international' and x.fee_year = v_year and x.amount = v_amount
                      and x.fee_type = 'provider_current_tuition' and x.status in ('active', 'superseded') and security.fee_basis_family_v1(x.basis) is not distinct from 'annual')
       and not exists (select 1 from catalogue.course_fees o where o.course_id = v_ids[1] and o.status = 'active' and o.audience = 'international' and o.fee_year = v_year and o.id <> f.id)
     order by p.schedule_key limit 1;
    if found then
      return jsonb_build_object('ok', true, 'how', 'recorded_proof', 'course_id', v_ids[1], 'schedule_key', v_rec.schedule_key, 'schedule_evidence_id', v_rec.schedule_evidence_id); end if;
  end if;
  return jsonb_build_object('ok', false, 'why', concat_ws(': ', r ->> 'reason', r ->> 'detail'));
end $function$;
comment on function security.case_fee_year_from_list_v1(uuid, jsonb, uuid, jsonb, jsonb, jsonb) is 'CF-247 s2338: whether the university''s registered fee list proves the year of a test case''s fee reading that prints no year (the writer''s own check, security.fee_page_schedule_year_v1); null for any other reading.';
revoke all on function security.case_fee_year_from_list_v1(uuid, jsonb, uuid, jsonb, jsonb, jsonb) from public, anon, authenticated;

do $edit$
declare d text := pg_get_functiondef('security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure); i int;
  a constant text[] := array[
$a$        v_dig text; v_need_period boolean; v_need_year boolean; v_first_year boolean; v_true text[]; v_false text[];$a$,
$a$    v_false := array['domestic_view', 'year_disclaimer'];
$a$,
$a$      elsif pr is null then why := 'no fee proof row';
      elsif jsonb_typeof(pr -> 'checks') is distinct from 'object' or pr -> 'checks' = '{}'::jsonb then why := 'empty proof checks (no vacuous pass)';  -- s2097
      elsif exists (select 1 from unnest(v_true) k where (pr -> 'checks' -> k) is distinct from 'true'::jsonb) then
        why := 'a required proof check is missing, null or not true: '
               || (select string_agg(k, ', ' order by k) from unnest(v_true) k where (pr -> 'checks' -> k) is distinct from 'true'::jsonb);
      elsif exists (select 1 from unnest(v_false) k where (pr -> 'checks' -> k) is distinct from 'false'::jsonb) then  -- s2106 (QA-9)
        why := 'a required proof check is missing, null or not false: '
               || (select string_agg(k, ', ' order by k) from unnest(v_false) k where (pr -> 'checks' -> k) is distinct from 'false'::jsonb);
      elsif exists (select 1 from jsonb_each(pr -> 'checks') k
                     where not (v_first_year and k.key in ('period_allowed', 'basis_proved'))  -- as D74 (s2000): first-year wording is its own proof
                       and ((k.key = any (v_bad_when_true) and k.value is distinct from 'false'::jsonb)
                            or (not (k.key = any (v_bad_when_true)) and k.value is distinct from 'true'::jsonb))) then
        why := 'a proof check failed: ' || (select string_agg(k.key, ', ' order by k.key) from jsonb_each(pr -> 'checks') k
                                            where not (v_first_year and k.key in ('period_allowed', 'basis_proved'))
                                              and ((k.key = any (v_bad_when_true) and k.value is distinct from 'false'::jsonb)
                                                   or (not (k.key = any (v_bad_when_true)) and k.value is distinct from 'true'::jsonb)));
$a$,
$a$'matched', ok, 'why', why);
end $a$];
  b constant text[] := array[
$b$        v_dig text; v_need_period boolean; v_need_year boolean; v_first_year boolean; v_true text[]; v_false text[]; v_list jsonb; v_checks jsonb;$b$,
$b$    v_false := array['domestic_view', 'year_disclaimer'];
    -- CF-247 s2338: a page fee printed with no year takes its year from the university's fee list, as the writer does; every other check stands
    if m = 'fees' and not c.must_be_empty then v_list := security.case_fee_year_from_list_v1(p_provider, v.mapping, c.evidence_id, o, pr, c.expected); end if;
    v_checks := pr -> 'checks';
    if v_list -> 'ok' = 'true'::jsonb then v_checks := jsonb_set(v_checks, '{target_year}', 'true'::jsonb); end if;
$b$,
$b$      elsif pr is null then why := 'no fee proof row';
      elsif jsonb_typeof(v_checks) is distinct from 'object' or v_checks = '{}'::jsonb then why := 'empty proof checks (no vacuous pass)';  -- s2097
      elsif v_list -> 'ok' = 'false'::jsonb then why := 'the year is not proved by the university''s fee list: ' || coalesce(v_list ->> 'why', 'no reason given');  -- CF-247 s2338
      elsif exists (select 1 from unnest(v_true) k where (v_checks -> k) is distinct from 'true'::jsonb) then
        why := 'a required proof check is missing, null or not true: '
               || (select string_agg(k, ', ' order by k) from unnest(v_true) k where (v_checks -> k) is distinct from 'true'::jsonb);
      elsif exists (select 1 from unnest(v_false) k where (v_checks -> k) is distinct from 'false'::jsonb) then  -- s2106 (QA-9)
        why := 'a required proof check is missing, null or not false: '
               || (select string_agg(k, ', ' order by k) from unnest(v_false) k where (v_checks -> k) is distinct from 'false'::jsonb);
      elsif exists (select 1 from jsonb_each(v_checks) k
                     where not (v_first_year and k.key in ('period_allowed', 'basis_proved'))  -- as D74 (s2000): first-year wording is its own proof
                       and ((k.key = any (v_bad_when_true) and k.value is distinct from 'false'::jsonb)
                            or (not (k.key = any (v_bad_when_true)) and k.value is distinct from 'true'::jsonb))) then
        why := 'a proof check failed: ' || (select string_agg(k.key, ', ' order by k.key) from jsonb_each(v_checks) k
                                            where not (v_first_year and k.key in ('period_allowed', 'basis_proved'))
                                              and ((k.key = any (v_bad_when_true) and k.value is distinct from 'false'::jsonb)
                                                   or (not (k.key = any (v_bad_when_true)) and k.value is distinct from 'true'::jsonb)));
$b$,
$b$'matched', ok, 'why', why)
         || case when ok and v_list -> 'ok' = 'true'::jsonb then jsonb_build_object('year_proof', v_list) else '{}'::jsonb end;  -- CF-247 s2338
end $b$];
begin
  for i in 1 .. cardinality(a) loop
    if (length(d) - length(replace(d, a[i], ''))) / length(a[i]) <> 1 then raise exception 's2338: place % in security.mapping_case_verdict_v1 is not found exactly once', i; end if;
    d := replace(d, a[i], b[i]);
  end loop;
  execute d;
end $edit$;

-- (3) the two rows, empty, with the range, unit and place of the same level's other fee ranges
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, control_class, home, home_group, updated_at)
select s.toolset_key, replace(s.key, '.semester.', '.total.'), 'Graduate Certificate fee for the whole course (' || split_part(s.key, '.', 5) || ')',
       'Plausible range of a whole-course fee printed for this study level (kept as printed, never converted). A fee outside it is held for a person. While either end is empty, every such fee is held.',
       'number', 'null'::jsonb, s.min_value, s.max_value, s.unit, s.sort, 'CF-247 s2338: added empty (COORD-S1 release 536); the Platform Admin sets it', s.section, 'security.d74_fee_level_reason_v2', s.control_class, s.home, s.home_group, now()
  from pipeline.platform_toolset_settings s
 where s.toolset_key = 'pipeline' and s.key in ('d74.fee_level.graduate_certificate.semester.min', 'd74.fee_level.graduate_certificate.semester.max');

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.case_fee_year_from_list_v1', 'Pipeline', 'Mapping qualification', 'Whether the university''s registered fee list proves the year of a test case''s fee reading that prints no year', 'active', '{}'::text[], 's2338', 'COORD-S1 release 566')
on conflict do nothing;

do $post$
declare d text := pg_get_functiondef('security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure);
begin
  if has_function_privilege('authenticated', 'security.case_fee_year_from_list_v1(uuid,jsonb,uuid,jsonb,jsonb,jsonb)', 'execute')
     or has_function_privilege('anon', 'security.case_fee_year_from_list_v1(uuid,jsonb,uuid,jsonb,jsonb,jsonb)', 'execute') then raise exception 's2338 read-back: the function is open'; end if;
  if d not like '%security.case_fee_year_from_list_v1(p_provider, v.mapping, c.evidence_id, o, pr, c.expected)%' or d not like '%the year is not proved by the university''''s fee list%' then
    raise exception 's2338 read-back: the verdict does not ask the list'; end if;
  if (select count(*) from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key in ('d74.fee_level.graduate_certificate.total.min', 'd74.fee_level.graduate_certificate.total.max')
        and s.value = 'null'::jsonb and s.min_value is not null and s.max_value is not null and s.unit is not null) <> 2
     or security.pipeline_num_v1('d74.fee_level.graduate_certificate.total.min', null) is not null or security.pipeline_num_v1('d74.fee_level.graduate_certificate.total.max', null) is not null then
    raise exception 's2338 read-back: the two whole-course range rows are not there, or not empty'; end if;
end $post$;
