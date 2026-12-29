-- Guards: UNTETHER-01 phase 5 (Untether-Cutover step 2, s2197; COORD-S1 release 324 §2 (c), S1-Acceptance 28 Dec 00:13 point 3): run after the
-- migration, then rolled back. Synthetic subjects only (test labels, not catalogue values; no job is switched, so active cron cannot move).
--   (C1) a pointer that names no expected state, or a job without expect_active, is refused (INVALID_INPUT).
--   (C2) a two-pair manifest whose second pair differs from its expected state is refused whole (UNTETHER_CUTOVER_CAS): the first pair, which
--        matched, is not written either, and no switch row is kept.
--   (C3) step A sets a pair to core. A step B that expects no row for it is refused and the pair keeps step A's proof; a step B that names
--        step A's state exactly moves it to a new rule-set version. Rolling B back returns step A's state; rolling A back returns old.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  d1 text := repeat('a', 64); d2 text := repeat('b', 64);
  g text := 's2197-test-registration'; v text := 's2197-test-rule-set-1'; v2 text := 's2197-test-rule-set-2'; b1 text := 's2197-test-reader-build-1';
  p1 jsonb; p2 jsonb; base jsonb; ra jsonb; rb jsonb; xa jsonb; xb jsonb; s0 jsonb; s1 jsonb; n0 bigint; c0 bigint; out jsonb := '{}'::jsonb;
begin
  s0 := security.untether_cutover_state_v1();
  if (s0 -> 'live_switches') is distinct from '[]'::jsonb then raise exception 's2197 fix (c) setup: a switch is live (%)', s0 -> 'live_switches'; end if;
  select count(*) into n0 from pipeline.untether_cutovers;
  select count(*) into c0 from pipeline.untether_read_pointers;
  base := jsonb_build_object('inventory_run', 's2197-fix-c', 'code_caller_rule', 'code-caller-v2', 'jobs_off', '[]'::jsonb, 'retiring', '[]'::jsonb);
  p1 := jsonb_build_object('operation', 's2197-test-op', 'subject_kind', 's2197-test-kind', 'subject_key', 'k1', 'route', 'core', 'copy_digest', d1,
                           'registration', g, 'rule_set_version', v, 'reader_build', b1, 'expect', null);
  p2 := jsonb_build_object('operation', 's2197-test-op', 'subject_kind', 's2197-test-kind', 'subject_key', 'k2', 'route', 'core', 'copy_digest', d2,
                           'registration', g, 'rule_set_version', v, 'reader_build', b1, 'expect', null);

  -- (C1) no expected state named
  begin
    perform security.untether_cutover_switch_v1(base || jsonb_build_object('pointers', jsonb_build_array(p1 - 'expect')), 's2197 fix (c): no expect', 'S1-Build');
    raise exception 's2197 (C1): a pointer without an expected state was switched';
  exception when others then if sqlerrm not like 'INVALID_INPUT: every pointer names the state it expects%' then raise; end if;
  end;
  begin
    perform security.untether_cutover_switch_v1(base || jsonb_build_object('jobs_off', jsonb_build_array(jsonb_build_object('name', 's2197-test-job'))),
                                                's2197 fix (c): job without expect_active', 'S1-Build');
    raise exception 's2197 (C1): a job without expect_active was switched';
  exception when others then if sqlerrm not like 'INVALID_INPUT: every job names the state it expects%' then raise; end if;
  end;

  -- (C2) the second pair expects a row that is not there: the whole switch is refused, the first pair is not written
  begin
    perform security.untether_cutover_switch_v1(base || jsonb_build_object('pointers', jsonb_build_array(p2,
              p1 || jsonb_build_object('expect', jsonb_build_object('route', 'core', 'copy_digest', d1, 'registration', g, 'rule_set_version', v, 'reader_build', b1)))),
              's2197 fix (c): second pair differs', 'S1-Build');
    raise exception 's2197 (C2): a manifest with a differing pair was switched';
  exception when others then if sqlerrm not like 'UNTETHER_CUTOVER_CAS: pointer s2197-test-op/s2197-test-kind/k1 is not in the state%' then raise; end if;
  end;
  if (select count(*) from pipeline.untether_cutovers) <> n0 or (select count(*) from pipeline.untether_read_pointers) <> c0
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k2', d2, g, v, b1) is distinct from 'old' then
    raise exception 's2197 (C2): a refused switch wrote something'; end if;
  out := out || jsonb_build_object('C12', 'no expect refused; one differing pair refuses the whole switch, nothing written');

  -- (C3) step A, then a step B with the wrong expectation (refused) and with the right one (taken)
  ra := security.untether_cutover_switch_v1(base || jsonb_build_object('pointers', jsonb_build_array(p1)), 's2197 fix (c): step A (rolled back)', 'S1-Build');
  begin
    perform security.untether_cutover_switch_v1(base || jsonb_build_object('pointers', jsonb_build_array(p1 || jsonb_build_object('rule_set_version', v2))),
                                                's2197 fix (c): step B expecting no row', 'S1-Build');
    raise exception 's2197 (C3): step B expecting no row overwrote step A';
  exception when others then if sqlerrm not like 'UNTETHER_CUTOVER_CAS: pointer%' then raise; end if;
  end;
  if security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, b1) is distinct from 'core'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v2, b1) is distinct from 'old' then
    raise exception 's2197 (C3): the refused step B changed the pair'; end if;
  rb := security.untether_cutover_switch_v1(base || jsonb_build_object('pointers', jsonb_build_array(p1 || jsonb_build_object('rule_set_version', v2,
          'expect', jsonb_build_object('route', 'core', 'copy_digest', d1, 'registration', g, 'rule_set_version', v, 'reader_build', b1)))),
          's2197 fix (c): step B expecting step A (rolled back)', 'S1-Build');
  if (rb ->> 'stands_on')::bigint is distinct from (ra ->> 'cutover')::bigint
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v2, b1) is distinct from 'core'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, b1) is distinct from 'old' then
    raise exception 's2197 (C3): step B with the right expectation was not taken (%)', rb; end if;
  xb := security.untether_cutover_rollback_v1((rb ->> 'cutover')::bigint, 's2197 fix (c): roll back B (rolled back)', 'S1-Build');
  if security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, b1) is distinct from 'core'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v2, b1) is distinct from 'old' then
    raise exception 's2197 (C3): rolling B back did not return step A''s state (%)', xb; end if;
  xa := security.untether_cutover_rollback_v1((ra ->> 'cutover')::bigint, 's2197 fix (c): roll back A (rolled back)', 'S1-Build');
  s1 := security.untether_cutover_state_v1();
  if security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, b1) is distinct from 'old'
     or (s1 -> 'live_switches') is distinct from '[]'::jsonb or s1 ->> 'pointers_md5' is distinct from s0 ->> 'pointers_md5'
     or s1 ->> 'cron_md5' is distinct from s0 ->> 'cron_md5' or (s1 ->> 'cron_active')::int is distinct from (s0 ->> 'cron_active')::int then
    raise exception 's2197 (C3): % / %', xa, s1; end if;
  out := out || jsonb_build_object('C3', jsonb_build_object('a', ra ->> 'cutover', 'b', rb ->> 'cutover', 'b_stands_on', rb ->> 'stands_on'));
  raise exception 'CF-DBTEST-PASSED s2197 fix (c): %; cron % unchanged; core pointers fingerprint unchanged', out, s1 ->> 'cron_active';
end
$t$;
