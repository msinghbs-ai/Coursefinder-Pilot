-- Guards: UNTETHER-01 phase 5 (Untether-Cutover step 2 (fee) dispatcher, s2197; COORD-S1 releases 320 §2 (b), 321 §2, 324 §2 (b)):
-- run after the migration, then rolled back. Synthetic subjects only (test labels, not catalogue values; no job is switched).
--   (E1) no core pointer for the pair: candidate false, route old (the caller reads no rule key).
--   (E2) a core pointer proved on the confirmed intended reader build: core, and the build is returned for the caller to require of the answer.
--   (E3) the copy, registration or rule set changed, or the rule set not given yet: candidate true, route old, no build returned.
--   (E4) a core pointer proved on another build: old.
--   (E5) the entry point writes nothing: the core pointers' fingerprint and the cron fingerprint end as they began.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  d1 text := repeat('a', 64); d2 text := repeat('b', 64);
  g text := 's2197-test-registration'; v text := 's2197-test-rule-set-1';
  bi text := security.reader_build_intended_v1() ->> 'build';
  base jsonb; r jsonb; r2 jsonb; rb jsonb; rb2 jsonb; s0 jsonb; s1 jsonb; e jsonb; out jsonb := '{}'::jsonb;
begin
  if bi is null then raise exception 's2197 route entry setup: no confirmed intended reader build (%)', security.reader_build_intended_v1(); end if;
  s0 := security.untether_cutover_state_v1();
  if (s0 -> 'live_switches') is distinct from '[]'::jsonb then raise exception 's2197 route entry setup: a switch is live (%)', s0 -> 'live_switches'; end if;
  base := jsonb_build_object('inventory_run', 's2197-route-entry', 'code_caller_rule', 'code-caller-v2', 'jobs_off', '[]'::jsonb, 'retiring', '[]'::jsonb);

  -- (E1) no pointer
  e := public.svc_untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v);
  if e is distinct from jsonb_build_object('candidate', false, 'route', 'old', 'why', 'NO_CORE_POINTER') then raise exception 's2197 (E1): %', e; end if;
  out := out || jsonb_build_object('E1', e);

  -- (E2) core on the confirmed build
  r := security.untether_cutover_switch_v1(base || jsonb_build_object('pointers', jsonb_build_array(jsonb_build_object('operation', 's2197-test-op',
         'subject_kind', 's2197-test-kind', 'subject_key', 'k1', 'route', 'core', 'copy_digest', d1, 'registration', g, 'rule_set_version', v,
         'reader_build', bi, 'expect', null))), 's2197 route entry: proved pair on the confirmed build (rolled back)', 'S1-Build');
  e := public.svc_untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', upper(d1), g, v);
  if e ->> 'route' is distinct from 'core' or e ->> 'reader_build' is distinct from bi or (e ->> 'candidate')::boolean is not true then raise exception 's2197 (E2): %', e; end if;
  out := out || jsonb_build_object('E2', 'core, build returned');

  -- (E3) any proof value changed, or the rule set not given yet: old, no build
  foreach e in array array[public.svc_untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d2, g, v),
                           public.svc_untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, 's2197-test-registration-other', v),
                           public.svc_untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, 's2197-test-rule-set-2'),
                           public.svc_untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, null)] loop
    if (e ->> 'candidate')::boolean is not true or e ->> 'route' is distinct from 'old' or e ? 'reader_build' and e ->> 'reader_build' is not null then
      raise exception 's2197 (E3): %', e; end if;
  end loop;
  out := out || jsonb_build_object('E3', 'candidate, old on a changed copy, registration or rule set, or none given (4 cases)');

  -- (E4) a pair proved on another build answers old (its own step, stacked; rolled back first)
  r2 := security.untether_cutover_switch_v1(base || jsonb_build_object('inventory_run', 's2197-route-entry-2', 'pointers', jsonb_build_array(jsonb_build_object('operation', 's2197-test-op',
          'subject_kind', 's2197-test-kind', 'subject_key', 'k2', 'route', 'core', 'copy_digest', d1, 'registration', g, 'rule_set_version', v,
          'reader_build', 's2197-test-other-build', 'expect', null))), 's2197 route entry: proved on another build (rolled back)', 'S1-Build');
  e := public.svc_untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k2', d1, g, v);
  if e ->> 'route' is distinct from 'old' or (e ->> 'candidate')::boolean is not true then raise exception 's2197 (E4): %', e; end if;
  out := out || jsonb_build_object('E4', 'another build: old');

  -- (E5) roll both back, latest first; nothing written by the entry point
  rb2 := security.untether_cutover_rollback_v1((r2 ->> 'cutover')::bigint, 's2197 route entry: roll back step 2 (rolled back)', 'S1-Build');
  rb := security.untether_cutover_rollback_v1((r ->> 'cutover')::bigint, 's2197 route entry: roll back step 1 (rolled back)', 'S1-Build');
  s1 := security.untether_cutover_state_v1();
  if (s1 -> 'live_switches') is distinct from '[]'::jsonb or s1 ->> 'cron_md5' is distinct from s0 ->> 'cron_md5'
     or public.svc_untether_read_route_v1('s2197-test-op', 's2197-test-kind', 'k1', d1, g, v) ->> 'route' is distinct from 'old' then
    raise exception 's2197 (E5): % / %', rb, s1; end if;
  out := out || jsonb_build_object('E5', 'both steps rolled back, latest first; cron unchanged');
  raise exception 'CF-DBTEST-PASSED s2197 route entry: %; build %; cron % unchanged', out, bi, s1 ->> 'cron_active';
end
$t$;
