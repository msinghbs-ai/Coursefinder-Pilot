-- Guards: UNTETHER-01 phase 5 (Untether-Cutover step 2, s2197; COORD-S1 release 258 §1 (a), 320 §2 (a) and (f), 321 §2 and §5): run after the
-- migration, then rolled back. Synthetic subjects only (the operation and subject names below are test labels, not catalogue values; no job
-- is switched, so active cron cannot move).
--   (P) the pointer table starts empty, so every pair reads 'old'; a pair switched to core reads 'core' only from the copy it was proved on.
--   (S) two stacked steps: step A sets pointer 1 to core and marks register item A retiring; step B stands on A (stands_on = A) and sets
--       pointer 2. The same manifest twice is refused (UNTETHER_CUTOVER_FENCE); rolling A back while B is live is refused (latest first).
--   (R2) rolling B back undoes B only: pointer 2 back to old, pointer 1 and register item A unchanged, A still live.
--   (R1) release 258 §1 (a): register item A is changed by someone else after the switch; rolling A back still restores pointer 1 first, and
--       the changed row is skipped and listed in the receipt, never raised. Pointers' core fingerprint and active cron end as they began.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  d1 text := repeat('a', 64); d2 text := repeat('b', 64); d3 text := repeat('c', 64);
  g text := 's2197-test-registration'; v text := 's2197-test-rule-set-1'; b1 text := 's2197-test-reader-build-1';
  ma jsonb; mb jsonb; ra jsonb; rb jsonb; bb jsonb; ba jsonb; s0 jsonb; s1 jsonb; s2 jsonb; s3 jsonb; v_reg_n int; out jsonb := '{}'::jsonb;
begin
  s0 := security.untether_cutover_state_v1();
  if (s0 -> 'live_switches') is distinct from '[]'::jsonb then raise exception 's2197 steps setup: a switch is live (%)', s0 -> 'live_switches'; end if;
  -- (P)
  if (select count(*) from pipeline.untether_read_pointers) <> 0 then raise exception 's2197 (P): the pointer table is not empty'; end if;
  if security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, b1) is distinct from 'old' then raise exception 's2197 (P): an unknown pair is not old'; end if;

  ma := jsonb_build_object('inventory_run', 's2197-steps', 'code_caller_rule', 'code-caller-v2', 'jobs_off', '[]'::jsonb,
          'retiring', jsonb_build_array(jsonb_build_object('kind', 'function', 'name', 's2197_test.step_a_object', 'replaced_by', 's2197 rehearsal')),
          'pointers', jsonb_build_array(jsonb_build_object('operation', 's2197-test-op', 'subject_kind', 's2197-test-kind', 'subject_key', 'k1',
                                                           'route', 'core', 'copy_digest', d1, 'registration', g, 'rule_set_version', v,
                                                           'reader_build', b1, 'expect', null, 'proof', jsonb_build_object('test', true))));
  mb := jsonb_build_object('inventory_run', 's2197-steps', 'code_caller_rule', 'code-caller-v2', 'jobs_off', '[]'::jsonb, 'retiring', '[]'::jsonb,
          'pointers', jsonb_build_array(jsonb_build_object('operation', 's2197-test-op', 'subject_kind', 's2197-test-kind', 'subject_key', 'k2',
                                                           'route', 'core', 'copy_digest', d2, 'registration', g, 'rule_set_version', v,
                                                           'reader_build', b1, 'expect', null)));
  -- (S) step A, then step B on top
  ra := security.untether_cutover_switch_v1(ma, 's2197 steps: step A (rolled back)', 'S1-Build');
  if security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, b1) is distinct from 'core'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d3, g, v, b1) is distinct from 'old'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', null, g, v, b1) is distinct from 'old' then
    raise exception 's2197 (P): the route does not follow the pointer and its copy'; end if;
  begin
    perform security.untether_cutover_switch_v1(ma, 's2197 steps: A twice', 'S1-Build');
    raise exception 's2197 (S): the same step was switched twice';
  exception when others then if sqlerrm not like 'UNTETHER_CUTOVER_FENCE%' then raise; end if;
  end;
  rb := security.untether_cutover_switch_v1(mb, 's2197 steps: step B (rolled back)', 'S1-Build');
  if (rb ->> 'stands_on')::bigint is distinct from (ra ->> 'cutover')::bigint or (rb ->> 'pointers_set')::int is distinct from 1 then
    raise exception 's2197 (S): step B does not stand on step A (%)', rb; end if;
  s1 := security.untether_cutover_state_v1();
  if jsonb_array_length(s1 -> 'live_switches') is distinct from 2 then raise exception 's2197 (S): live switches %', s1 -> 'live_switches'; end if;
  begin
    perform security.untether_cutover_rollback_v1((ra ->> 'cutover')::bigint, 's2197 steps: A before B', 'S1-Build');
    raise exception 's2197 (S): step A was rolled back under step B';
  exception when others then if sqlerrm not like 'UNTETHER_CUTOVER_FENCE: a later step%' then raise; end if;
  end;
  out := out || jsonb_build_object('S', jsonb_build_object('a', ra ->> 'cutover', 'b', rb ->> 'cutover', 'b_stands_on', rb ->> 'stands_on'));

  -- (R2) roll B back: B only
  bb := security.untether_cutover_rollback_v1((rb ->> 'cutover')::bigint, 's2197 steps: roll back B (rolled back)', 'S1-Build');
  s2 := security.untether_cutover_state_v1();
  if security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k2', d2, g, v, b1) is distinct from 'old'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, b1) is distinct from 'core'
     or (select status from pipeline.component_register where kind = 'function' and name = 's2197_test.step_a_object') is distinct from 'retiring'
     or (s2 -> 'live_switches') is distinct from jsonb_build_array((ra ->> 'cutover')::bigint)
     or (bb ->> 'pointers_restored')::int is distinct from 1 or jsonb_array_length(bb -> 'skipped') is distinct from 0 then
    raise exception 's2197 (R2): % / %', bb, s2; end if;
  out := out || jsonb_build_object('R2', jsonb_build_object('pointers_restored', bb -> 'pointers_restored', 'still_live', s2 -> 'live_switches'));

  -- (R1) someone changes step A's register row after the switch; the rollback restores the pointer and lists the row
  update pipeline.component_register set status = 'active', note = 'changed after the switch (s2197 test)'
   where kind = 'function' and name = 's2197_test.step_a_object';
  ba := security.untether_cutover_rollback_v1((ra ->> 'cutover')::bigint, 's2197 steps: roll back A (rolled back)', 'S1-Build');
  s3 := security.untether_cutover_state_v1();
  select count(*) into v_reg_n from pipeline.component_register where kind = 'function' and name = 's2197_test.step_a_object' and status = 'active';
  if security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, b1) is distinct from 'old'
     or (ba ->> 'pointers_restored')::int is distinct from 1 or jsonb_array_length(ba -> 'skipped') is distinct from 1
     or ba -> 'skipped' -> 0 ->> 'name' is distinct from 's2197_test.step_a_object' or ba -> 'skipped' -> 0 ->> 'why' is distinct from 'register row changed since the switch'
     or v_reg_n is distinct from 1 or (s3 -> 'live_switches') is distinct from '[]'::jsonb
     or s3 ->> 'pointers_md5' is distinct from s0 ->> 'pointers_md5' or s3 ->> 'cron_md5' is distinct from s0 ->> 'cron_md5'
     or (s3 ->> 'cron_active')::int is distinct from (s0 ->> 'cron_active')::int then
    raise exception 's2197 (R1): % / %', ba, s3; end if;
  if (select prior -> 'skipped' from pipeline.untether_cutovers where id = (ba ->> 'rollback')::bigint) is distinct from ba -> 'skipped' then
    raise exception 's2197 (R1): the skipped row is not recorded in the rollback receipt'; end if;
  out := out || jsonb_build_object('R1', jsonb_build_object('pointers_restored', ba -> 'pointers_restored', 'skipped', ba -> 'skipped', 'receipts', ba -> 'receipts_since_switch'));
  raise exception 'CF-DBTEST-PASSED s2197 steps: % cron % unchanged; core pointers fingerprint unchanged', out, s3 ->> 'cron_active';
end
$t$;
