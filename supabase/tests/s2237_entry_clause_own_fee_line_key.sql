-- Guards: CF-247 s2237 EntryClause-OwnFeeLineKey (COORD-S1 release 409 §1). Run after the migration, then rolled back. No course, university,
-- address or page text is named here: the courses are every active course without a live entry requirement at a university whose entry heading
-- rule is set (chosen read-only by query); a stand-in fee-line value is set globally only inside this rolled-back test.
--   (A) with no value for aer.clause_fee_line_patterns, no course is verified and every course that reaches the locator is FEE_LINE_RULE_NOT_SET;
--   (B) with a broad fee-line value, no course is held for a missing fee-line or currency rule, no verified clause holds a line the value matches,
--       and the fee reader's fees.currency_patterns is unchanged;
--   (C) the validator's qualified set, the D74 build key and the active jobs are unchanged.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_vmd5 text := security.pilot_write_validator_md5_v1(); v_bkey text := security.d74_build_key_v1(); v_cron bigint;
  v_courses uuid[]; b jsonb; a jsonb; v_cur text; v_fee jsonb := '["(?:[$€£]|\\m(?:AUD|USD|NZD|GBP|EUR)\\M)\\s*[0-9][0-9,.]*"]';
  v_ver int; v_bad int; v_prov int;
begin
  select count(*) into v_cron from cron.job where active;
  select md5(coalesce(string_agg(r.scope || coalesce(r.provider_id::text, '') || r.value::text, '|' order by r.scope, r.provider_id), '')) into v_cur
    from pipeline.reader_rules r where r.field = 'fees' and r.rule_key = 'currency_patterns';
  v_courses := array(select c.id from catalogue.courses c
                      where c.lifecycle_status = 'active'
                        and security.reader_rule_v1(c.provider_id, 'aer', 'heading_sections', null) is not null
                        and security.reader_rule_v1(c.provider_id, 'aer', 'clause_fee_line_patterns', null) is null
                        and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active'));
  if cardinality(v_courses) = 0 then raise exception 's2237: no course to test'; end if;
  -- (A)
  select jsonb_object_agg(reason, n) into b from (select reason, count(*) n from security.admit_now_entry_clause_proofs_v1(v_courses) group by 1) z;
  if coalesce((b->>'ROW_VERIFIED')::int, 0) > 0 or coalesce((b->>'FEE_LINE_RULE_NOT_SET')::int, 0) = 0
     or exists (select 1 from jsonb_object_keys(b) k where k in ('CURRENCY_RULE_NOT_SET', 'FEE_LINE_NOT_ENTRY', 'CLAUSE_FOUND')) then
    raise exception 's2237 (A): with no value a course was verified or reached the locator: %', b; end if;
  -- (B)
  perform security.reader_rule_set_v1('global', null, 'aer', 'clause_fee_line_patterns', v_fee, 's2237 rolled-back test');
  select jsonb_object_agg(reason, n) into a from (select reason, count(*) n from security.admit_now_entry_clause_proofs_v1(v_courses) group by 1) z;
  select count(*), count(*) filter (where x.clause ~* security.mapping_autobuild_alt_v1(v_fee)), count(distinct x.provider_id) into v_ver, v_bad, v_prov
    from security.admit_now_entry_clause_proofs_v1(v_courses) x where x.reason = 'ROW_VERIFIED';
  if v_bad > 0 or a ? 'FEE_LINE_RULE_NOT_SET' or a ? 'CURRENCY_RULE_NOT_SET' then
    raise exception 's2237 (B): with a fee-line value: verified %, holding a fee line %, reasons %', v_ver, v_bad, a; end if;
  if (select md5(coalesce(string_agg(r.scope || coalesce(r.provider_id::text, '') || r.value::text, '|' order by r.scope, r.provider_id), '')) from pipeline.reader_rules r
       where r.field = 'fees' and r.rule_key = 'currency_patterns') is distinct from v_cur then
    raise exception 's2237 (B): the fee reader''s key changed'; end if;
  -- (C)
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 or security.d74_build_key_v1() is distinct from v_bkey or (select count(*) from cron.job where active) <> v_cron then
    raise exception 's2237 (C): the validator, the D74 build key or the active jobs changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2237: % courses; before %; after %; verified % at % universities', cardinality(v_courses), b, a, v_ver, v_prov;
end $t$;
