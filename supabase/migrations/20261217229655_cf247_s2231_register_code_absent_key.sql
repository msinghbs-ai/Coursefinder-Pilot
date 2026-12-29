-- CF-247 s2231 Identity-RegisterCodeAbsentKey (named by COORD-S1 under item 2 of the Platform Admin's 26 Dec 2026 list, release 389 §2,
-- recorded in V743-DECISION-AUTHORITY.md 29 Dec 2026 05:55 by release 390 §1). General engine change: key first, so #2629
-- (Identity-EveryCountry, s2224, migration 229660) goes live with the "no register code" refusal already configurable at the two universities
-- that need it, and there is no window in which a page that states its course has no register code can be matched by exact name.
--   * One statement: the rule key all.register_code_absent_patterns is registered in pipeline.reader_rule_keys with its label and description
--     and NO value. Label, help, kind, unit and sort are byte for byte the row #2629's migration inserts (its own insert is
--     `on conflict do nothing`, so it becomes a no-op once this is live). Only change_ref names this change.
--   * Read by nothing until #2629 is live: no function names the key today (checked after the insert). With no value set anywhere, nothing reads
--     differently. S3-FieldConfig sets the values per university through security.reader_rule_set_v1 (configuration, RULE 0 §2), not here.
-- No catalogue value: no country, register, university, code, word, pattern or title is written here. No reader_rules or reader_rules_country row.
-- G3 untouched (no consumer object). Nothing dropped or deleted. No function, table, index, setting, job or schedule added or changed.
-- No temporary objects. Spend: none.
-- Replaces: nothing (the key's registration in #2629's migration 20261217229660 becomes a no-op; that file is not changed here)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2231-register-code-absent-key-contract.spec.mjs; rolled-back database test supabase/tests/s2231_register_code_absent_key.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the key table

do $guard$
begin
  if exists (select 1 from pipeline.reader_rules r where r.field = 'all' and r.rule_key = 'register_code_absent_patterns') then
    raise exception 's2231: a value for all.register_code_absent_patterns already exists; this change registers the key with no value'; end if;
  if exists (select 1 from pipeline.reader_rules_country r where r.field = 'all' and r.rule_key = 'register_code_absent_patterns') then
    raise exception 's2231: a country value for all.register_code_absent_patterns already exists; this change registers the key with no value'; end if;
  perform set_config('s2231.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2231.build_key', security.d74_build_key_v1(), true);
  perform set_config('s2231.cron', (select count(*)::text from cron.job where active), true);
  perform set_config('s2231.keys', (select count(*)::text from pipeline.reader_rule_keys), true);
  perform set_config('s2231.had', (select count(*)::text from pipeline.reader_rule_keys where field = 'all' and rule_key = 'register_code_absent_patterns'), true);
end $guard$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('all', 'register_code_absent_patterns', 'Course identity: page states the course has no register code',
        'Regular expressions (case ignored) over the stored page text for wording that states the course has no code on its country''s register (for example a code column that says the course has none). A page that matches is a contradiction for course identity: the exact-name step does not match it (A14). A code that is simply not printed is not a contradiction. Set per university or per country; no value means no page is read this way.',
        'regex_list', null, 0, 'patterns', 'security.course_identity_v2 (s2224)', true, 53, 'CF-247 s2231 Identity-RegisterCodeAbsentKey (COORD-S1 release 389 §2); read by s2224 Identity-EveryCountry')
on conflict do nothing;

do $post$
declare v_fn text;
begin
  if not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'all' and k.rule_key = 'register_code_absent_patterns'
                    and k.value_kind = 'regex_list' and k.allowed is null and k.min_items = 0 and k.unit = 'patterns' and k.shown) then
    raise exception 's2231: the key is not registered as written'; end if;
  if (select count(*) from pipeline.reader_rule_keys) <> current_setting('s2231.keys')::bigint + 1 - current_setting('s2231.had')::bigint then
    raise exception 's2231: more than the one key moved'; end if;
  if exists (select 1 from pipeline.reader_rules r where r.field = 'all' and r.rule_key = 'register_code_absent_patterns')
     or exists (select 1 from pipeline.reader_rules_country r where r.field = 'all' and r.rule_key = 'register_code_absent_patterns') then
    raise exception 's2231: a value was written'; end if;
  select string_agg(p.oid::regprocedure::text, ', ') into v_fn from pg_proc p where p.prosrc like '%register_code_absent_patterns%';
  if v_fn is not null and not exists (select 1 from pg_proc where proname = 'course_identity_v2') then
    raise exception 's2231: a function reads the key before s2224 is live: %', v_fn; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2231.validator_md5', true) then
    raise exception 's2231: the validator qualified set moved'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s2231.build_key', true) then
    raise exception 's2231: the D74 build key moved'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2231.cron', true) then
    raise exception 's2231: the active jobs moved'; end if;
end $post$;
