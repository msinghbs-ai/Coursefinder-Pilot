-- Guards: UNTETHER-01 phase 5 (Untether-Cutover step 2, s2197; COORD-S1 release 324 §2 (a), S1-Acceptance 28 Dec 00:13 point 1): run after the
-- migration, then rolled back. Synthetic subjects only (the operation, subject and object names below are test labels, not catalogue values; no
-- job is switched, so active cron cannot move).
--   (D1) a manifest that names the same pointer pair twice is refused as a whole (UNTETHER_CUTOVER_DUPLICATE): no switch row, no pointer row.
--   (D2) the same register object twice, and (D3) the same job twice, are refused the same way.
--   (O)  a step that sets two pairs is rolled back in reverse order of writing (the rollback receipt's pointer_restore_order), and both pairs
--        read old again; the core pointers' fingerprint ends as it began.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  d1 text := repeat('a', 64); d2 text := repeat('b', 64);
  g text := 's2197-test-registration'; v text := 's2197-test-rule-set-1'; b1 text := 's2197-test-reader-build-1';
  p1 jsonb; p2 jsonb; m jsonb; base jsonb; r jsonb; rb jsonb; s0 jsonb; s1 jsonb; n0 bigint; c0 bigint; k0 bigint; out jsonb := '{}'::jsonb;
begin
  s0 := security.untether_cutover_state_v1();
  if (s0 -> 'live_switches') is distinct from '[]'::jsonb then raise exception 's2197 fix (a) setup: a switch is live (%)', s0 -> 'live_switches'; end if;
  select count(*) into n0 from pipeline.untether_cutovers;
  select count(*) into c0 from pipeline.untether_read_pointers;
  select count(*) into k0 from pipeline.component_register where name like 's2197_test.%';
  base := jsonb_build_object('inventory_run', 's2197-fix-a', 'code_caller_rule', 'code-caller-v2', 'jobs_off', '[]'::jsonb, 'retiring', '[]'::jsonb);
  p1 := jsonb_build_object('operation', 's2197-test-op', 'subject_kind', 's2197-test-kind', 'subject_key', 'k1', 'route', 'core', 'copy_digest', d1,
                           'registration', g, 'rule_set_version', v, 'reader_build', b1, 'expect', null);
  p2 := jsonb_build_object('operation', 's2197-test-op', 'subject_kind', 's2197-test-kind', 'subject_key', 'k2', 'route', 'core', 'copy_digest', d2,
                           'registration', g, 'rule_set_version', v, 'reader_build', b1, 'expect', null);

  -- (D1) the same pair twice (the second naming another copy): refused whole
  m := base || jsonb_build_object('pointers', jsonb_build_array(p1, p1 || jsonb_build_object('copy_digest', d2)));
  begin
    perform security.untether_cutover_switch_v1(m, 's2197 fix (a): same pair twice', 'S1-Build');
    raise exception 's2197 (D1): a manifest naming the same pair twice was switched';
  exception when others then if sqlerrm not like 'UNTETHER_CUTOVER_DUPLICATE%' then raise; end if;
  end;
  if (select count(*) from pipeline.untether_cutovers) <> n0 or (select count(*) from pipeline.untether_read_pointers) <> c0
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, b1) is distinct from 'old'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d2, g, v, b1) is distinct from 'old' then
    raise exception 's2197 (D1): something was written by a refused manifest'; end if;

  -- (D2) the same register object twice
  m := base || jsonb_build_object('pointers', jsonb_build_array(p1), 'retiring', jsonb_build_array(
         jsonb_build_object('kind', 'function', 'name', 's2197_test.dup_object', 'replaced_by', 's2197 fix (a)'),
         jsonb_build_object('kind', 'function', 'name', 's2197_test.dup_object', 'replaced_by', 's2197 fix (a) again')));
  begin
    perform security.untether_cutover_switch_v1(m, 's2197 fix (a): same register object twice', 'S1-Build');
    raise exception 's2197 (D2): a manifest naming the same register object twice was switched';
  exception when others then if sqlerrm not like 'UNTETHER_CUTOVER_DUPLICATE%' then raise; end if;
  end;

  -- (D3) the same job twice (refused before the job is even looked up)
  m := base || jsonb_build_object('jobs_off', jsonb_build_array(jsonb_build_object('name', 's2197-test-job', 'expect_active', true),
                                                                 jsonb_build_object('name', 's2197-test-job', 'expect_active', true)));
  begin
    perform security.untether_cutover_switch_v1(m, 's2197 fix (a): same job twice', 'S1-Build');
    raise exception 's2197 (D3): a manifest naming the same job twice was switched';
  exception when others then if sqlerrm not like 'UNTETHER_CUTOVER_DUPLICATE%' then raise; end if;
  end;
  if (select count(*) from pipeline.untether_cutovers) <> n0 or (select count(*) from pipeline.untether_read_pointers) <> c0
     or (select count(*) from pipeline.component_register where name like 's2197_test.%') <> k0 then
    raise exception 's2197 (D2/D3): something was written by a refused manifest'; end if;
  out := out || jsonb_build_object('D', 'pair, register object and job named twice: each refused whole, nothing written');

  -- (O) two pairs in one step; the rollback restores them latest written first
  r := security.untether_cutover_switch_v1(base || jsonb_build_object('pointers', jsonb_build_array(p1, p2)), 's2197 fix (a): two pairs (rolled back)', 'S1-Build');
  if (r ->> 'pointers_set')::int is distinct from 2
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, b1) is distinct from 'core'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k2', d2, g, v, b1) is distinct from 'core' then
    raise exception 's2197 (O): the step did not set both pairs (%)', r; end if;
  rb := security.untether_cutover_rollback_v1((r ->> 'cutover')::bigint, 's2197 fix (a): roll back two pairs (rolled back)', 'S1-Build');
  s1 := security.untether_cutover_state_v1();
  if rb -> 'pointer_restore_order' is distinct from '["s2197-test-op/s2197-test-kind/k2", "s2197-test-op/s2197-test-kind/k1"]'::jsonb
     or (select prior -> 'pointer_restore_order' from pipeline.untether_cutovers where id = (rb ->> 'rollback')::bigint) is distinct from rb -> 'pointer_restore_order'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, b1) is distinct from 'old'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k2', d2, g, v, b1) is distinct from 'old'
     or (s1 -> 'live_switches') is distinct from '[]'::jsonb or s1 ->> 'pointers_md5' is distinct from s0 ->> 'pointers_md5'
     or s1 ->> 'cron_md5' is distinct from s0 ->> 'cron_md5' then
    raise exception 's2197 (O): % / %', rb, s1; end if;
  out := out || jsonb_build_object('O', rb -> 'pointer_restore_order');
  raise exception 'CF-DBTEST-PASSED s2197 fix (a): %; cron % unchanged; core pointers fingerprint unchanged', out, s1 ->> 'cron_active';
end
$t$;
