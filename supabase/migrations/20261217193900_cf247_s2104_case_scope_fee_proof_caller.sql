-- CF-247 s2104 Engine-ReaderGateMaintenance: case qualification accepts the evidence the read path uses, requires the fee proof keys as JSON true,
-- and the qualifier and two admission routes test the caller by request identity (COORD-S1 release 93 §1 (P0) and §3 fix-now part; S3-Build
-- QA 04:12 and QA-8 05:14; Untether-Core C6 helper s2101).
--   * Defect 1 (P0): pipeline.mapping_module_qualifications held no 'cases' row. s2097's scope check accepted only evidence bound in
--     pipeline.coverage_course_pages, but real case evidence is also a newer stored copy of the bound address, the page of an active official
--     course link, or a page of the course identified by its stored copy (CRICOS, then the university's own code, then the exact title) such as
--     the course's fees page. UNSW v25, Melbourne v59 and UTS v32 all failed on scope alone.
--   * Fix 1: new security.case_evidence_in_scope_v1(provider, field, evidence): the university's own page, and either bound to one of its courses
--     (as before), or tied to exactly one of its active courses: the stored copy's identity names one course (and agrees with any bound copy of
--     the same address), or, with no identity, the address names one course (a bound copy of the same address, else an active official link to
--     the same course page).
--     A page that is only another field's configured companion page is refused. Another university's page, evidence that is not an item of the
--     job, and a page tied to two courses are refused.
--   * Defect 2 (QA 04:12, QA-8): a fees positive passed on the keys present: a single quote_on_page true could pass; checks were read as text
--     (the string "true" passed as true); the first-year exception came from the proof's period alone; fee.period (which the reader prefers) and
--     fee_period could disagree.
--   * Fix 2: quote_on_page and aud_value must be present and JSON true; target_year when the draft declares a year; period_allowed and
--     basis_proved when it declares a period, except on a consistent first year (proof, output and expected period all first year). Every
--     check is compared as a JSON boolean (fees and intakes). An output whose two periods disagree fails. A refusal saves no successor.
--   * Defect 3 (release 93 §3): the qualifier (cases and v2), security.on_demand_scope_v1 and security.fee_schedule_register_v1 tested the caller
--     with current_user <> 'postgres', which inside a SECURITY DEFINER function is always the owner, so any signed-in user passed.
--   * Fix 3: security.caller_is_direct_or_service_v1() (s2101) replaces it; every other caller keeps the route's rank (scope 3, fees 5, qualify 5).
-- No case, mapping, qualification or catalogue row is changed by this migration. G3 untouched. Nothing dropped or deleted. No catalogue value in
-- code. No job, schedule or spend.
-- Replaces: the bound-page-only case scope; the text comparison of proof checks; the current_user caller test in these four functions
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2104-case-scope-fee-proof-caller-contract.spec.mjs; rolled-back database test supabase/tests/s2104_case_scope_fee_proof_caller.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function security.case_evidence_in_scope_v1(p_provider uuid, p_field text, p_evidence uuid)
returns boolean language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2104 (release 93 §1): a qualification case's evidence is in scope when it is a page the read path uses for one course of this
-- university and this field: the university's own page, bound to one of its courses, or tied to exactly one of its active courses by the stored
-- copy's identity (GOLD2 order) or, with no identity, by its address. Another field's companion page alone is not this field's page.
declare v_url text; v_ident uuid[]; v_tied uuid[];
begin
  select e.source_url into v_url from pipeline.evidence_artifacts e where e.id = p_evidence;
  if v_url is null or security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then return false; end if;
  -- another field's configured companion page, and not this field's
  if exists (select 1 from (select distinct s.module from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module <> p_field) f
              cross join lateral jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, f.module, 'companion_pages', '[]'::jsonb)) = 'array'
                                                                then security.reader_rule_v1(p_provider, f.module, 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
              where v_url ~ cp)
     and not exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, p_field, 'companion_pages', '[]'::jsonb)) = 'array'
                                                                then security.reader_rule_v1(p_provider, p_field, 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                      where v_url ~ cp) then
    return false;
  end if;
  -- bound to a course of this university (s2097, unchanged)
  if exists (select 1 from pipeline.coverage_course_pages g join catalogue.courses co on co.id = g.course_id
              where g.evidence_id = p_evidence and g.status = 'bound' and co.provider_id = p_provider) then
    return true;
  end if;
  -- GOLD2 order: the stored copy's identity (CRICOS, own code, exact title) decides; it must name one course and agree with any bound address
  v_ident := array(select distinct s.course_id from security.stored_copy_identity_v1(p_provider, p_evidence) s
                     join catalogue.courses co on co.id = s.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active');
  if cardinality(v_ident) > 1 then return false; end if;
  v_tied := array(select distinct g.course_id from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e2 on e2.id = g.evidence_id
                    join catalogue.courses co on co.id = g.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active'
                   where g.status = 'bound' and split_part(e2.source_url, '#', 1) = split_part(v_url, '#', 1));
  if cardinality(v_ident) = 1 then return cardinality(v_tied) = 0 or v_ident[1] = any (v_tied); end if;
  -- no identity: the address must name one course (a bound address, else an active official link to the same course page)
  if cardinality(v_tied) = 0 then
    v_tied := array(select distinct l.course_id from catalogue.course_links l
                      join catalogue.courses co on co.id = l.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active'
                     where l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, v_url));
  end if;
  return cardinality(v_tied) = 1;
end $f$;
comment on function security.case_evidence_in_scope_v1(uuid, text, uuid) is
  'CF-247 s2104: true when a qualification case''s evidence is a page the read path uses for one course of the university and that field (own page; bound, or tied to exactly one active course by stored-copy identity or address).';
revoke all on function security.case_evidence_in_scope_v1(uuid, text, uuid) from public, anon, authenticated;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2104 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2104 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- the case qualifier: scope, fee proof keys, JSON booleans, caller
select pg_temp.cf_edit_def('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure, '2451e5319141372a478e001440e93b05',
  array[
$o1$  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then$o1$,
$o2$        v_build text; v_manifest_sha text; v_dig text; v_pos int; v_neg int; v_need_period boolean; v_need_year boolean; v_target int;$o2$,
$o3$      elsif not exists (select 1 from pipeline.coverage_course_pages g join catalogue.courses co on co.id = g.course_id
                         where g.evidence_id = c.evidence_id and g.status = 'bound' and co.provider_id = p_provider) then
        why := 'cross-scope: the case evidence is not a bound page of this university';$o3$,
$o4$        pr := (select e from jsonb_array_elements(coalesce(o -> 'd74_proof' -> 'rows', '[]'::jsonb)) e where e ->> 'field' = m limit 1);$o4$,
$o5$          elsif c.expected ? 'period' and (o ->> 'fee_period') is distinct from (c.expected ->> 'period') then why := 'period differs';$o5$,
$o6$          elsif exists (select 1 from jsonb_each_text(coalesce(pr -> 'checks', '{}'::jsonb)) k
                         where not (pr ->> 'period' = 'first_year' and k.key in ('period_allowed', 'basis_proved'))  -- as D74 (s2000): first-year wording is its own proof
                           and ((k.key = any (v_bad_when_true) and k.value <> 'false') or (not (k.key = any (v_bad_when_true)) and k.value <> 'true'))) then
            why := 'a proof check failed: ' || (select string_agg(k.key, ', ' order by k.key) from jsonb_each_text(coalesce(pr -> 'checks', '{}'::jsonb)) k
                                                where not (pr ->> 'period' = 'first_year' and k.key in ('period_allowed', 'basis_proved'))
                                                  and ((k.key = any (v_bad_when_true) and k.value <> 'false') or (not (k.key = any (v_bad_when_true)) and k.value <> 'true')));
          else ok := true; end if;$o6$,
$o7$          elsif exists (select 1 from jsonb_each_text(coalesce(pr -> 'checks', '{}'::jsonb)) k
                         where (k.key = any (v_bad_when_true) and k.value <> 'false') or (not (k.key = any (v_bad_when_true)) and k.value <> 'true')) then$o7$,
$o8$                        where (pw -> 'checks' ->> 'quote_on_page') = 'true' and (pw -> 'checks' ->> 'read_date') = 'true'
                          and (pw -> 'checks' ->> 'target_year') = 'true')) then  -- CF-247 s2091: one passing proof row per expected row$o8$],
  array[
$n1$  if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) < 5 then  -- CF-247 s2104 (release 93 §3)$n1$,
$n2$        v_build text; v_manifest_sha text; v_dig text; v_pos int; v_neg int; v_need_period boolean; v_need_year boolean; v_target int;
        v_first_year boolean;  -- CF-247 s2104$n2$,
$n3$      -- CF-247 s2104 (release 93 §1): exactly the evidence the read path uses for a course and this field at this university
      elsif not security.case_evidence_in_scope_v1(p_provider, m, c.evidence_id) then
        why := 'cross-scope: the case evidence is not a page the read path uses for one course and this field at this university';$n3$,
$n4$        pr := (select e from jsonb_array_elements(coalesce(o -> 'd74_proof' -> 'rows', '[]'::jsonb)) e where e ->> 'field' = m limit 1);
        -- CF-247 s2104: the first-year exception holds only for a consistent first-year output, proof and expected period
        v_first_year := coalesce(m = 'fees' and pr ->> 'period' = 'first_year' and coalesce(o -> 'fee' ->> 'period', o ->> 'fee_period') = 'first_year'
                                 and (not c.expected ? 'period' or c.expected ->> 'period' = 'first_year'), false);$n4$,
$n5$          -- CF-247 s2104: the output states one period (fee.period, as the reader prefers it, and fee_period agree)
          elsif o -> 'fee' ? 'period' and o ? 'fee_period' and (o -> 'fee' ->> 'period') is distinct from (o ->> 'fee_period') then why := 'conflicting periods in the output';
          elsif c.expected ? 'period' and coalesce(o -> 'fee' ->> 'period', o ->> 'fee_period') is distinct from (c.expected ->> 'period') then why := 'period differs';$n5$,
$n6$          -- CF-247 s2104 (release 93 §1, QA 04:12): the required proof keys are present and JSON true: quote on page and AUD value always, the
          -- target year when the draft declares a year, period allowed and basis proved when it declares a period (not on a consistent first year)
          elsif exists (select 1 from unnest(array['quote_on_page', 'aud_value']
                                             || case when v_need_year then array['target_year'] else '{}'::text[] end
                                             || case when v_need_period and not v_first_year then array['period_allowed', 'basis_proved'] else '{}'::text[] end) k
                         where (pr -> 'checks' -> k) is distinct from 'true'::jsonb) then
            why := 'a required proof check is missing, null or not true: '
                   || (select string_agg(k, ', ' order by k) from unnest(array['quote_on_page', 'aud_value']
                                             || case when v_need_year then array['target_year'] else '{}'::text[] end
                                             || case when v_need_period and not v_first_year then array['period_allowed', 'basis_proved'] else '{}'::text[] end) k
                         where (pr -> 'checks' -> k) is distinct from 'true'::jsonb);
          elsif exists (select 1 from jsonb_each(pr -> 'checks') k
                         where not (v_first_year and k.key in ('period_allowed', 'basis_proved'))  -- as D74 (s2000): first-year wording is its own proof
                           and ((k.key = any (v_bad_when_true) and k.value is distinct from 'false'::jsonb)
                                or (not (k.key = any (v_bad_when_true)) and k.value is distinct from 'true'::jsonb))) then
            why := 'a proof check failed: ' || (select string_agg(k.key, ', ' order by k.key) from jsonb_each(pr -> 'checks') k
                                                where not (v_first_year and k.key in ('period_allowed', 'basis_proved'))
                                                  and ((k.key = any (v_bad_when_true) and k.value is distinct from 'false'::jsonb)
                                                       or (not (k.key = any (v_bad_when_true)) and k.value is distinct from 'true'::jsonb)));
          else ok := true; end if;$n6$,
$n7$          elsif exists (select 1 from jsonb_each(pr -> 'checks') k  -- CF-247 s2104: JSON booleans, never the text 'true'
                         where (k.key = any (v_bad_when_true) and k.value is distinct from 'false'::jsonb) or (not (k.key = any (v_bad_when_true)) and k.value is distinct from 'true'::jsonb)) then$n7$,
$n8$                        where (pw -> 'checks' -> 'quote_on_page') = 'true'::jsonb and (pw -> 'checks' -> 'read_date') = 'true'::jsonb
                          and (pw -> 'checks' -> 'target_year') = 'true'::jsonb)) then  -- CF-247 s2091: one passing proof row per expected row (s2104: JSON booleans)$n8$]);

-- the caller test by request identity (release 93 §3): the qualifier's entry point and the two admission routes
select pg_temp.cf_edit_def('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure, 'e4bcb03afceae9963c7e9735f5ef0776',
  array[$c1$  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then$c1$],
  array[$d1$  if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) < 5 then  -- CF-247 s2104 (release 93 §3)$d1$]);
select pg_temp.cf_edit_def('security.on_demand_scope_v1(uuid,text[])'::regprocedure, '0a802641e6361252a51ccd76320105e4',
  array[$c2$  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 3 then$c2$],
  array[$d2$  if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) < 3 then  -- CF-247 s2104 (release 93 §3)$d2$]);
select pg_temp.cf_edit_def('security.fee_schedule_register_v1(uuid,text,integer,text,text,text,text,text,text)'::regprocedure, '440e80e61161e0138a131ae7f35d20b0',
  array[$c3$  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then$c3$],
  array[$d3$  if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) < 5 then  -- CF-247 s2104 (release 93 §3)$d3$]);

-- read-back
do $rb$
declare d text; f regprocedure;
begin
  d := pg_get_functiondef('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure);
  if strpos(d, 'security.case_evidence_in_scope_v1(p_provider, m, c.evidence_id)') = 0 or strpos(d, 'a required proof check is missing, null or not true') = 0
     or strpos(d, 'jsonb_each_text(coalesce(pr -> ''checks''') > 0 or strpos(d, 'conflicting periods in the output') = 0 then
    raise exception 's2104 read-back: the case qualifier is not fixed'; end if;
  foreach f in array array['security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure, 'security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure,
                           'security.on_demand_scope_v1(uuid,text[])'::regprocedure, 'security.fee_schedule_register_v1(uuid,text,integer,text,text,text,text,text,text)'::regprocedure] loop
    if strpos(pg_get_functiondef(f), 'current_user <> ''postgres''') > 0 or strpos(pg_get_functiondef(f), 'security.caller_is_direct_or_service_v1()') = 0 then
      raise exception 's2104 read-back: % still tests current_user', f; end if;
  end loop;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2104 read-back: build drift is not empty'; end if;
end $rb$;
