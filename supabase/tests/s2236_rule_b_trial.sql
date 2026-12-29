-- Guards: CF-247 s2236 IntakeWording-FromSignedText (COORD-S1 release 407 §1): with the start wording read from the signed text, the Rule B
-- qualification trial at the university release 407 names gives one date for each month. Run after the migration, then rolled back. The
-- university is looked up by name read-only; its label values are set only inside this test (the same two as the main test
-- supabase/tests/s2236_intake_wording_signed_text.sql, from which this trial was moved so each stays inside its time).
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  wl uuid; q jsonb; v_n int; v_cron bigint;
  labels jsonb := '["^\\s*intake( periods)?\\s*$", "^\\s*starting dates\\s*$"]';
begin
  select count(*) into v_cron from cron.job where active;
  select id into wl from catalogue.providers where canonical_name = 'The University of Western Australia';
  if wl is null then raise exception 's2236 Rule B trial: the proof university is not found'; end if;
  if security.reader_rule_v1(wl, 'intakes', 'wording_label_patterns', null) is not null then
    raise exception 's2236 Rule B trial: the proof university already has label patterns (the trial would not show the change)'; end if;
  perform security.reader_rule_set_v1('provider', wl, 'intakes', 'wording_label_patterns', labels, 's2236 rolled-back Rule B trial');
  q := security.intake_rule_b_qualify_one_v1(wl);
  select count(*) into v_n from jsonb_each(coalesce(q->'dates', '{}'::jsonb)) d where (select count(*) from jsonb_object_keys(d.value)) <> 1;
  if v_n > 0 or jsonb_typeof(q->'dates') is distinct from 'object' or (select count(*) from jsonb_object_keys(q->'dates')) = 0 then
    raise exception 's2236 Rule B trial: the signed wording does not give one date for each month: months with more than one date %, dates %', v_n, q->'dates'; end if;
  if (select count(*) from cron.job where active) <> v_cron then raise exception 's2236 Rule B trial: the active jobs changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2236 Rule B trial: months %', q->'dates';
end $t$;
