-- CF-247 s2061: rolled back. The four split-block keys are registered (fees), shown, and a {year} pattern passes the key check; the rules digest
-- picks a provider row of them up (fees.schedule_*); no value is set by the migration.
do $t$
declare n int; d0 text; d1 text; p uuid;
begin
  select count(*) into n from pipeline.reader_rule_keys where field = 'fees' and rule_key in ('schedule_block_year_patterns', 'schedule_block_fee_patterns',
    'schedule_block_heading_patterns', 'schedule_block_end_patterns') and value_kind = 'regex_list' and shown;
  if n <> 4 then raise exception 'keys registered: %', n; end if;
  if exists (select from pipeline.reader_rules where field = 'fees' and rule_key like 'schedule\_block\_%') then raise exception 'a value was set'; end if;
  perform security.reader_rule_check_v1('fees', 'schedule_block_fee_patterns', '["\\m{year} annual tuition fee"]'::jsonb, null);
  select provider_id into p from pipeline.reader_rules where field = 'fees' and scope = 'provider' and state = 'active' limit 1;
  d0 := security.fee_schedule_rules_digest_v1(p);
  perform security.reader_rule_apply_v1('provider', p, 'fees', 'schedule_block_fee_patterns', '["\\m{year} annual tuition fee"]'::jsonb, 's2061 test', null);
  d1 := security.fee_schedule_rules_digest_v1(p);
  if d0 = d1 then raise exception 'the rules digest did not include the split-block key'; end if;
  raise exception 'CF-DBTEST-PASSED s2061 keys registered; digest covers them';
end $t$;
