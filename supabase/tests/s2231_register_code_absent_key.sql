-- Guards: CF-247 s2231 Identity-RegisterCodeAbsentKey (COORD-S1 release 389 §2). Run after the migration, then rolled back.
--   (A) the key all.register_code_absent_patterns is registered once, as #2629's migration writes it (kind, unit, sort, shown; label and help
--       compared by md5 61cc68ac with the row in #2629's 20261217229660_cf247_s2224_identity_every_country.sql), with no value at global, country or university scope;
--   (B) read by nothing: no function names the key while s2224 is not live, and security.reader_rule_v1 answers the default for every active
--       provider, so nothing reads differently;
--   (C) the configuration route takes it: a direct session sets an invented pattern for one provider through security.reader_rule_set_v1
--       (provider chosen by id order; the value is a fixture word, not a catalogue value), reads it back with security.reader_rule_v1, and the
--       global answer is unchanged; a second registration with #2629's statement is a no-op;
--   (D) the validator's qualified set, the D74 build key and the active jobs are unchanged.
-- Every assertion is null-safe (is distinct from). Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  k record; v_n bigint; v_prov uuid; v_got jsonb; v_fn text; v_vmd5 text; v_bkey text; v_cron bigint; v_keys bigint;
begin
  v_vmd5 := security.pilot_write_validator_md5_v1(); v_bkey := security.d74_build_key_v1();
  select count(*) into v_cron from cron.job where active;

  -- (A)
  select count(*) into v_n from pipeline.reader_rule_keys where field = 'all' and rule_key = 'register_code_absent_patterns';
  if v_n is distinct from 1::bigint then raise exception 's2231 (A): key rows %', v_n; end if;
  select * into k from pipeline.reader_rule_keys where field = 'all' and rule_key = 'register_code_absent_patterns';
  if (k.value_kind, k.allowed, k.min_items, k.unit, k.used_by, k.shown, k.sort)
     is distinct from ('regex_list'::text, null::jsonb, 0, 'patterns'::text, 'security.course_identity_v2 (s2224)'::text, true, 53) then
    raise exception 's2231 (A): key row differs: %', to_jsonb(k); end if;
  if md5(k.label || '|' || k.help) is distinct from '61cc68ac2c773fa5441978eb2974ee28' then raise exception 's2231 (A): label or help differs from #2629''s row'; end if;
  if exists (select 1 from pipeline.reader_rules r where r.field = 'all' and r.rule_key = 'register_code_absent_patterns')
     or exists (select 1 from pipeline.reader_rules_country r where r.field = 'all' and r.rule_key = 'register_code_absent_patterns') then
    raise exception 's2231 (A): a value is set'; end if;

  -- (B)
  select string_agg(p.oid::regprocedure::text, ', ') into v_fn from pg_proc p where p.prosrc like '%register_code_absent_patterns%';
  if v_fn is not null and not exists (select 1 from pg_proc where proname = 'course_identity_v2') then
    raise exception 's2231 (B): read before s2224 is live: %', v_fn; end if;
  select count(*) into v_n from catalogue.providers p
   where p.lifecycle_status = 'active' and security.reader_rule_v1(p.id, 'all', 'register_code_absent_patterns', '"s2231-default"'::jsonb) is distinct from '"s2231-default"'::jsonb;
  if v_n is distinct from 0::bigint then raise exception 's2231 (B): % active providers read a value', v_n; end if;

  -- (C)
  select p.id into v_prov from catalogue.providers p where p.lifecycle_status = 'active' order by p.id limit 1;
  if v_prov is null then raise exception 's2231 (C) setup: no active provider'; end if;
  perform security.reader_rule_set_v1('provider', v_prov, 'all', 'register_code_absent_patterns', '["s2231 fixture no code"]'::jsonb, 's2231 rolled-back test');
  v_got := security.reader_rule_v1(v_prov, 'all', 'register_code_absent_patterns', '[]'::jsonb);
  if v_got is distinct from '["s2231 fixture no code"]'::jsonb then raise exception 's2231 (C): read back %', v_got; end if;
  if security.reader_rule_v1(null, 'all', 'register_code_absent_patterns', '"s2231-default"'::jsonb) is distinct from '"s2231-default"'::jsonb then
    raise exception 's2231 (C): the global answer moved'; end if;
  select count(*) into v_keys from pipeline.reader_rule_keys;
  insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
  values ('all', 'register_code_absent_patterns', 'x', 'x', 'regex_list', null, 0, 'patterns', 'x', true, 53, 'x') on conflict do nothing;
  if (select count(*) from pipeline.reader_rule_keys) is distinct from v_keys
     or (select label from pipeline.reader_rule_keys where field = 'all' and rule_key = 'register_code_absent_patterns') is distinct from k.label then
    raise exception 's2231 (C): a second registration was not a no-op'; end if;

  -- (D)
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 then raise exception 's2231 (D): the validator qualified set moved'; end if;
  if security.d74_build_key_v1() is distinct from v_bkey then raise exception 's2231 (D): the D74 build key moved'; end if;
  if (select count(*) from cron.job where active) is distinct from v_cron then raise exception 's2231 (D): the active jobs moved'; end if;

  raise exception 'CF-DBTEST-PASSED s2231 (A) to (D); provider % read back %', v_prov, v_got;
end $t$;
