-- CF-247 s2171 (COORD-S1 release 162 item 1): the phase 4 run-case table, its store and its read, rolled back. Fixture rows only (no live id).
--   (1) two rows stored; (2) the same run stored again adds nothing; (3) the read returns both, in harness and case order, values intact;
--   (4) a bad run id or digest is refused with INVALID_INPUT; (5) a bad class is refused by the table.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
do $t$
declare r jsonb; n int; out text[] := '{}'; v_run bigint := -1; ok boolean;
  rows jsonb := jsonb_build_array(
    jsonb_build_object('harness', 'list', 'case_no', 0, 'field', 'english', 'old_value', jsonb_build_object('v', 'x'), 'new_value', jsonb_build_object('v', 'y'), 'class', 'review'),
    jsonb_build_object('harness', 'accordion', 'case_no', 0, 'field', 'aer', 'class', 'config_gap', 'proposed_class', 'a', 'detail', jsonb_build_object('refusal', 'RULE_KEY_MISSING')));
begin
  select coalesce(max(c.run_id), 0) + 1 into v_run from pipeline.untether_phase4_run_cases c;
  r := public.svc_untether_phase4_cases_store_v1(v_run, repeat('b', 64), repeat('a', 64), rows);
  if (r->>'added')::int <> 2 then raise exception '(1) % added, expected 2', r; end if;
  out := array_append(out, '1 two rows stored');
  r := public.svc_untether_phase4_cases_store_v1(v_run, repeat('b', 64), repeat('a', 64), rows);
  if (r->>'added')::int <> 0 then raise exception '(2) a second store added %', r; end if;
  out := array_append(out, '2 a second store adds nothing');
  select count(*) into n from security.untether_phase4_run_cases_v1(v_run);
  if n <> 2 or (select string_agg(x.harness, ',' order by x.harness, x.case_no) from security.untether_phase4_run_cases_v1(v_run) x) <> 'accordion,list'
     or (select x.new_value->>'v' from security.untether_phase4_run_cases_v1(v_run) x where x.harness = 'list') <> 'y'
     or (select x.proposed_class from security.untether_phase4_run_cases_v1(v_run) x where x.harness = 'accordion') <> 'a' then
    raise exception '(3) read back wrong'; end if;
  out := array_append(out, '3 the read returns both rows with their values');
  ok := false;
  begin perform public.svc_untether_phase4_cases_store_v1(0, repeat('b', 64), repeat('a', 64), rows); exception when sqlstate '22023' then ok := true; end;
  if not ok then raise exception '(4) run id 0 accepted'; end if;
  ok := false;
  begin perform public.svc_untether_phase4_cases_store_v1(v_run + 1, 'short', repeat('a', 64), rows); exception when sqlstate '22023' then ok := true; end;
  if not ok then raise exception '(4) a bad pin digest accepted'; end if;
  out := array_append(out, '4 bad input refused');
  ok := false;
  begin perform public.svc_untether_phase4_cases_store_v1(v_run + 1, repeat('b', 64), repeat('a', 64), jsonb_build_array(jsonb_build_object('harness', 'list', 'case_no', 0, 'class', 'pass')));
  exception when check_violation then ok := true; end;
  if not ok then raise exception '(5) a bad class accepted'; end if;
  out := array_append(out, '5 a bad class refused');
  raise exception 'CF-DBTEST-PASSED s2171_phase4_run_cases: % checks: %', cardinality(out), array_to_string(out, '; ');
end $t$;
