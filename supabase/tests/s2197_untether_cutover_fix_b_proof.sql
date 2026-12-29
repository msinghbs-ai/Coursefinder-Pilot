-- Guards: UNTETHER-01 phase 5 (Untether-Cutover step 2, s2197; COORD-S1 releases 321 §2 and 324 §2 (b), S1-Acceptance condition (6) item 6):
-- run after the migration, then rolled back. Synthetic subjects only (test labels, not catalogue values; no job is switched).
--   (B0) a core pointer that does not name all four things it was proved on (copy SHA-256, registration, rule-set version, reader build) is
--        refused (INVALID_INPUT), and the table refuses such a row directly.
--   (B1) the pointer row records all four; the route answers core only when all four match.
--   (B2) any one of the four changed, or not given, answers old.
--   (B3) the rollback returns the pair to old with no proof values; the core pointers' fingerprint ends as it began.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  d1 text := repeat('a', 64); d2 text := repeat('b', 64);
  g text := 's2197-test-registration'; v text := 's2197-test-rule-set-1'; b1 text := 's2197-test-reader-build-1';
  p1 jsonb; base jsonb; r jsonb; rb jsonb; s0 jsonb; s1 jsonb; row1 pipeline.untether_read_pointers%rowtype; k text; out jsonb := '{}'::jsonb;
begin
  s0 := security.untether_cutover_state_v1();
  if (s0 -> 'live_switches') is distinct from '[]'::jsonb then raise exception 's2197 fix (b) setup: a switch is live (%)', s0 -> 'live_switches'; end if;
  base := jsonb_build_object('inventory_run', 's2197-fix-b', 'code_caller_rule', 'code-caller-v2', 'jobs_off', '[]'::jsonb, 'retiring', '[]'::jsonb);
  p1 := jsonb_build_object('operation', 's2197-test-op', 'subject_kind', 's2197-test-kind', 'subject_key', 'k1', 'route', 'core', 'copy_digest', d1,
                           'registration', g, 'rule_set_version', v, 'reader_build', b1, 'expect', null);

  -- (B0) each of the four left out of a core pointer: refused
  foreach k in array array['copy_digest', 'registration', 'rule_set_version', 'reader_build'] loop
    begin
      perform security.untether_cutover_switch_v1(base || jsonb_build_object('pointers', jsonb_build_array(p1 - k)), 's2197 fix (b): no ' || k, 'S1-Build');
      raise exception 's2197 (B0): a core pointer without % was switched', k;
    exception when others then if sqlerrm not like 'INVALID_INPUT: every pointer needs%' then raise; end if;
    end;
  end loop;
  begin
    insert into pipeline.untether_read_pointers (operation, subject_kind, subject_key, route, copy_digest, registration, rule_set_version)
    values ('s2197-test-op', 's2197-test-kind', 'k-direct', 'core', d1, g, v);
    raise exception 's2197 (B0): the table took a core row without a reader build';
  exception when check_violation then null;
  end;
  out := out || jsonb_build_object('B0', 'core without any one of the four refused by the switch and by the table');

  -- (B1) all four recorded; core only on all four
  r := security.untether_cutover_switch_v1(base || jsonb_build_object('pointers', jsonb_build_array(p1)), 's2197 fix (b): proved pair (rolled back)', 'S1-Build');
  select * into row1 from pipeline.untether_read_pointers where operation = 's2197-test-op' and subject_kind = 's2197-test-kind' and subject_key = 'k1';
  if row1.route is distinct from 'core' or row1.copy_digest is distinct from d1 or row1.registration is distinct from g
     or row1.rule_set_version is distinct from v or row1.reader_build is distinct from b1 or row1.set_by_cutover is distinct from (r ->> 'cutover')::bigint then
    raise exception 's2197 (B1): the pointer row does not record the four it was proved on'; end if;
  if security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, b1) is distinct from 'core'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', upper(d1), g, v, b1) is distinct from 'core' then
    raise exception 's2197 (B1): all four match and the route is not core'; end if;

  -- (B2) any one changed or missing: old
  if security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d2, g, v, b1) is distinct from 'old'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, 's2197-test-registration-other', v, b1) is distinct from 'old'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, 's2197-test-rule-set-2', b1) is distinct from 'old'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, 's2197-test-reader-build-2') is distinct from 'old'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', null, g, v, b1) is distinct from 'old'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, null, v, b1) is distinct from 'old'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, null, b1) is distinct from 'old'
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, null) is distinct from 'old' then
    raise exception 's2197 (B2): a changed or missing proof value still answers core'; end if;
  out := out || jsonb_build_object('B12', 'core on all four; copy, registration, rule set or build changed or missing: old (8 cases)');

  -- (B3) rollback: back to old, proof values cleared
  rb := security.untether_cutover_rollback_v1((r ->> 'cutover')::bigint, 's2197 fix (b): roll back (rolled back)', 'S1-Build');
  select * into row1 from pipeline.untether_read_pointers where operation = 's2197-test-op' and subject_kind = 's2197-test-kind' and subject_key = 'k1';
  s1 := security.untether_cutover_state_v1();
  if row1.route is distinct from 'old' or row1.copy_digest is not null or row1.registration is not null or row1.rule_set_version is not null or row1.reader_build is not null
     or security.untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v, b1) is distinct from 'old'
     or (s1 -> 'live_switches') is distinct from '[]'::jsonb or s1 ->> 'pointers_md5' is distinct from s0 ->> 'pointers_md5'
     or s1 ->> 'cron_md5' is distinct from s0 ->> 'cron_md5' then
    raise exception 's2197 (B3): % / %', rb, s1; end if;
  out := out || jsonb_build_object('B3', rb -> 'pointers_restored');
  raise exception 'CF-DBTEST-PASSED s2197 fix (b): %; cron % unchanged; core pointers fingerprint unchanged', out, s1 ->> 'cron_active';
end
$t$;
