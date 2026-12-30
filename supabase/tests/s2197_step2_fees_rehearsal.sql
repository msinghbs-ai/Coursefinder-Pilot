-- Guards: probe only (never merged): Untether-Cutover, the fees family step, rolled back (COORD-S1 releases 475, 481 and 487 section 4). Generated from the manifest of untether-equivalence 52660933123, main 8fd9acd9, read digest 0b1c28cd.
--   (A) the manifest is read against live: every list is registered and active, and its registration, rule set and stored copy are those it names (computed outside from the same live reads);
--   (B) the switch stands on step 1; step 1's lists move from the older build to this one; the same manifest twice is refused;
--   (C) every list reads by the new route on this build only; another copy, registration, rule set or build reads by the old one;
--   (D) where the comparison's rows are given: the live writer takes them by the new route, and no live fee's amount changes;
--   (E) the rollback restores step 1's rows and nothing else of it; the lists read as before the switch; no fee, job or register row differs.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
do $t$
declare
  m jsonb := $m${"inventory_run":"fees-family (untether-equivalence 52660933123, main 8fd9acd9, read digest 0b1c28cd)","code_caller_rule":"code-caller-v2","jobs_off":[],"retiring":[],"pointers":[{"operation":"fee_schedule_block","subject_kind":"fee_schedule_registration","subject_key":"acu_2027","route":"core","copy_digest":"20acca4c33714a5bf370d82793e78eb918d8937ac1fc2824330fe7d34c63f0e2","registration":"e532bb3d615d3a99b2fcd760e65b9f15183d5f358a40a40bafef0c1ab20813a2","rule_set_version":"7f77bd89dcf272334ff5cb0e1eea0b09178fdb916f546fe0d314de33a44c0332","reader_build":"8fd9acd95189","proof":{"evidence_id":"3783606d-abd7-46cd-ab7f-7dc9692c6ec3","keys_resolved":16,"comparison":"untether-equivalence 52660933123, main 8fd9acd9, read digest 0b1c28cd"},"expect":{"route":"core","copy_digest":"20acca4c33714a5bf370d82793e78eb918d8937ac1fc2824330fe7d34c63f0e2","registration":"e532bb3d615d3a99b2fcd760e65b9f15183d5f358a40a40bafef0c1ab20813a2","rule_set_version":"7f77bd89dcf272334ff5cb0e1eea0b09178fdb916f546fe0d314de33a44c0332","reader_build":"ab625ae58695"}},{"operation":"fee_schedule_block","subject_kind":"fee_schedule_registration","subject_key":"nida_bfa_intl_2027","route":"core","copy_digest":"13f9f991356a81931bfe64a5aa071a87da6973c1a5c0be363ec467ce49aecc08","registration":"dbf32c6df4507859460c119721720370bd084d1746871370592c8acb8a7b77d9","rule_set_version":"94a2c04b38dfb6f845d496d16163a1d9347920cba8bbb02700438199285d16d6","reader_build":"8fd9acd95189","proof":{"evidence_id":"58d0b028-e850-4aec-a30c-0b4bdc81028e","keys_resolved":21,"comparison":"untether-equivalence 52660933123, main 8fd9acd9, read digest 0b1c28cd"},"expect":{"route":"core","copy_digest":"13f9f991356a81931bfe64a5aa071a87da6973c1a5c0be363ec467ce49aecc08","registration":"dbf32c6df4507859460c119721720370bd084d1746871370592c8acb8a7b77d9","rule_set_version":"94a2c04b38dfb6f845d496d16163a1d9347920cba8bbb02700438199285d16d6","reader_build":"ab625ae58695"}},{"operation":"fee_schedule_block","subject_kind":"fee_schedule_registration","subject_key":"csu_intl_2027_oncampus","route":"core","copy_digest":"44624ee3f9fb15ff391467c4a9bfe6398e948012ea17399743dec16743d174bd","registration":"8d2b90c9b58ae6064ad5ad1d42dd2984b8ff3385d2971a3317d549e85f792396","rule_set_version":"8d1d73be4c0023e7268657a64832999fc32a34636238c14033e57299b5b1d2aa","reader_build":"8fd9acd95189","proof":{"evidence_id":"edd919c3-8b0c-42b1-8209-9fe1fad62302","keys_resolved":16,"comparison":"untether-equivalence 52660933123, main 8fd9acd9, read digest 0b1c28cd"},"expect":null},{"operation":"fee_schedule_block","subject_kind":"fee_schedule_registration","subject_key":"newcastle_ug_2027","route":"core","copy_digest":"79aeecfa6cc0dda4dcf330cf7f89336e9c7538bc5cf2b3438398492764d0e342","registration":"84d0e1418eba78a888f22389a0ba3afa1d9a88887a6776939d46eddd0a7f1338","rule_set_version":"651a3bd2e324607bfdcfa1e120e5005ba8ee175e028f9256252c4195fa7283c6","reader_build":"8fd9acd95189","proof":{"evidence_id":"c13bc2fc-c3a3-4698-96c9-ac0a2a69a95a","keys_resolved":16,"comparison":"untether-equivalence 52660933123, main 8fd9acd9, read digest 0b1c28cd"},"expect":null},{"operation":"fee_schedule_block","subject_kind":"fee_schedule_registration","subject_key":"01241g_2027_b98e7d95036e","route":"core","copy_digest":"d308d1f0bba1d7de22f9e2fd5d01d5fa22b1c71edfae3ee90230cecf3ed9289e","registration":"09d0d587f051de7f64008450221f519259da2cd6d67817277536666288acd296","rule_set_version":"e74ad995fca7c636ca64a8b138811c0fcaacdc809c51b4009f6861faa5f6e6af","reader_build":"8fd9acd95189","proof":{"evidence_id":"ed201a60-57b7-4b7e-a17a-f3ce16c07242","keys_resolved":17,"comparison":"untether-equivalence 52660933123, main 8fd9acd9, read digest 0b1c28cd"},"expect":null}]}$m$; cr jsonb := $m${"acu_2027":"00004G","nida_bfa_intl_2027":"00756M","csu_intl_2027_oncampus":"00005F","newcastle_ug_2027":"00109J","01241g_2027_b98e7d95036e":"01241G"}$m$; lrows jsonb := $m${}$m$;
  bi text := security.reader_build_intended_v1() ->> 'build'; s0 jsonb; s1 jsonb; s2 jsonb; sw jsonb; rb jsonb; p jsonb; r jsonb; n int; n_old int := 0; n_moved int := 0; v_provs uuid[]; fa0 text; fa1 text; v_say text[] := '{}';
  v_reg record; v_rd text; v_read jsonb; v_part jsonb; v_rws jsonb; i int; v_chunk int := greatest(1, coalesce(nullif(public.svc_worker_settings_v1() ->> 'reading.fee_schedule_apply_rows', '')::numeric, 50)::int); v_applied int; v_reason text; t0 timestamptz := clock_timestamp();
begin
  if security.reader_build_intended_v1() ->> 'state' is distinct from 'confirmed' or bi is distinct from m #>> '{pointers,0,reader_build}' then raise exception 'setup: the confirmed build is %, the manifest names %', bi, m #>> '{pointers,0,reader_build}'; end if;
  s0 := security.untether_cutover_state_v1(); n := jsonb_array_length(m -> 'pointers');
  -- (A)
  for p in select * from jsonb_array_elements(m -> 'pointers') loop
    select g.* into v_reg from pipeline.fee_schedule_registrations g where g.schedule_key = p ->> 'subject_key' and g.state = 'active' and not g.capture_only;
    if v_reg.schedule_key is null or v_reg.provider_cricos is distinct from cr ->> (p ->> 'subject_key') then raise exception '(A) % is not an active list of its provider', p ->> 'subject_key'; end if;
    if not exists (select 1 from pipeline.evidence_artifacts e where e.id = (p #>> '{proof,evidence_id}')::uuid and e.content_hash = p ->> 'copy_digest' and e.source_url = v_reg.url) then raise exception '(A) the copy of % is not the one named', p ->> 'subject_key'; end if;
    if public.svc_untether_read_route_v1(p ->> 'operation', p ->> 'subject_kind', p ->> 'subject_key', p ->> 'copy_digest', p ->> 'registration', p ->> 'rule_set_version') ->> 'route' is distinct from 'old' then raise exception '(A) % already reads by the new route', p ->> 'subject_key'; end if;
    v_provs := v_provs || array(select distinct i.provider_id from catalogue.provider_identifiers i where upper(btrim(i.identifier)) = upper(btrim(v_reg.provider_cricos)));
  end loop;
  select md5(coalesce(string_agg(f.id::text || ':' || f.amount::text || ':' || coalesce(f.fee_year::text, '') || ':' || f.status, ',' order by f.id), '')) into fa0 from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id where c.provider_id = any (v_provs) and f.status = 'active';
  -- (B)
  sw := security.untether_cutover_switch_v1(m, 'fees family rehearsal (rolled back)', 'S1-Build');
  s1 := security.untether_cutover_state_v1();
  if (sw ->> 'pointers_set')::int <> n or sw ->> 'stands_on' is distinct from s0 ->> 'live_switch' or s1 ->> 'cron_md5' <> s0 ->> 'cron_md5' or s1 ->> 'register_md5' <> s0 ->> 'register_md5' then raise exception '(B) the switch: % / %', sw, s1; end if;
  begin perform security.untether_cutover_switch_v1(m, 'twice', 'S1-Build'); raise exception '(B) the same manifest was switched twice';
  exception when others then if sqlerrm not like 'UNTETHER_CUTOVER%' then raise; end if; end;
  -- (C)
  for p in select * from jsonb_array_elements(m -> 'pointers') loop
    r := public.svc_untether_read_route_v1(p ->> 'operation', p ->> 'subject_kind', p ->> 'subject_key', p ->> 'copy_digest', p ->> 'registration', p ->> 'rule_set_version');
    if r ->> 'route' is distinct from 'core' or r ->> 'reader_build' is distinct from bi then raise exception '(C) % does not read by the new route: %', p ->> 'subject_key', r; end if;
    foreach r in array array[public.svc_untether_read_route_v1(p ->> 'operation', p ->> 'subject_kind', p ->> 'subject_key', repeat('0', 64), p ->> 'registration', p ->> 'rule_set_version'),
        public.svc_untether_read_route_v1(p ->> 'operation', p ->> 'subject_kind', p ->> 'subject_key', p ->> 'copy_digest', repeat('0', 64), p ->> 'rule_set_version'),
        public.svc_untether_read_route_v1(p ->> 'operation', p ->> 'subject_kind', p ->> 'subject_key', p ->> 'copy_digest', p ->> 'registration', repeat('0', 64)),
        jsonb_build_object('route', security.untether_read_route_v1(p ->> 'operation', p ->> 'subject_kind', p ->> 'subject_key', p ->> 'copy_digest', p ->> 'registration', p ->> 'rule_set_version', 'another-build'))] loop
      if r ->> 'route' is distinct from 'old' then raise exception '(C) % reads by the new route on something it was not proved on', p ->> 'subject_key'; end if; n_old := n_old + 1;
    end loop;
    if jsonb_typeof(p -> 'expect') = 'object' then n_moved := n_moved + 1; end if;
  end loop;
  v_say := v_say || format('%s lists switched on build %s, standing on step %s; %s of them moved from the older build; %s of %s changed readings answer old', n, bi, sw ->> 'stands_on', n_moved, n_old, 4 * n);
  -- (D)
  for p in select * from jsonb_array_elements(m -> 'pointers') loop
    if not lrows ? (p ->> 'subject_key') then continue; end if;
    select g.* into v_reg from pipeline.fee_schedule_registrations g where g.schedule_key = p ->> 'subject_key' and g.state = 'active';
    v_rd := to_jsonb(public.svc_fee_schedule_rules_digest_v1(v_reg.provider_cricos)) ->> 'digest'; v_applied := 0; v_reason := null;
    v_read := jsonb_build_object('route', 'core', 'operation', 'fee_schedule_block', 'op_version', 1, 'build', bi, 'rule_digest', p ->> 'rule_set_version', 'request_id', 'fees-family-rehearsal:' || (p ->> 'subject_key'), 'evidence_id', p #>> '{proof,evidence_id}', 'sha256', p ->> 'copy_digest');
    for i in 0 .. ((jsonb_array_length(lrows -> (p ->> 'subject_key') -> 'rows') - 1) / v_chunk) loop
      select jsonb_agg((x - 'raw') || jsonb_build_object('quote', x ->> 'raw', 'rules_digest', v_rd, 'read_route', v_read) order by o) into v_rws from jsonb_array_elements(lrows -> (p ->> 'subject_key') -> 'rows') with ordinality a(x, o) where o > i * v_chunk and o <= (i + 1) * v_chunk;
      v_part := public.svc_fee_schedule_apply_verified_v1(v_reg.provider_cricos, v_reg.fee_year, p ->> 'subject_key', (p #>> '{proof,evidence_id}')::uuid, p ->> 'copy_digest', lrows -> (p ->> 'subject_key') ->> 'year_context', v_rws);
      v_applied := v_applied + coalesce((v_part ->> 'applied')::int, 0); v_reason := coalesce(v_part ->> 'reason', v_reason);
    end loop;
    v_say := v_say || format('%s: %s rows given to the writer, %s written%s', p ->> 'subject_key', jsonb_array_length(lrows -> (p ->> 'subject_key') -> 'rows'), v_applied, coalesce(' (' || v_reason || ')', ''));
  end loop;
  select md5(coalesce(string_agg(f.id::text || ':' || f.amount::text || ':' || coalesce(f.fee_year::text, '') || ':' || f.status, ',' order by f.id), '')) into fa1 from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id where c.provider_id = any (v_provs) and f.status = 'active';
  if fa1 <> fa0 then raise exception '(D) a live fee differs under the new route: %', v_say; end if;
  -- (E)
  rb := security.untether_cutover_rollback_v1((sw ->> 'cutover')::bigint, 'fees family rehearsal: roll back (rolled back)', 'S1-Build');
  s2 := security.untether_cutover_state_v1();
  if s2 ->> 'pointers_md5' is distinct from s0 ->> 'pointers_md5' or s2 -> 'live_switches' is distinct from s0 -> 'live_switches' or s2 ->> 'cron_md5' <> s0 ->> 'cron_md5' or s2 ->> 'register_md5' <> s0 ->> 'register_md5' or jsonb_array_length(rb -> 'skipped') <> 0 then raise exception '(E) the rollback: % / % / %', rb, s0, s2; end if;
  for p in select * from jsonb_array_elements(m -> 'pointers') loop
    if public.svc_untether_read_route_v1(p ->> 'operation', p ->> 'subject_kind', p ->> 'subject_key', p ->> 'copy_digest', p ->> 'registration', p ->> 'rule_set_version') ->> 'route' is distinct from 'old' then raise exception '(E) % still reads by the new route', p ->> 'subject_key'; end if;
  end loop;
  raise exception 'CF-DBTEST-PASSED fees family rehearsal: %; rollback restored % pointers, step 1 as before, jobs % and register unchanged, no live fee changed; % s', array_to_string(v_say, '; '), rb ->> 'pointers_restored', s2 ->> 'cron_active', round(extract(epoch from clock_timestamp() - t0)::numeric, 1);
end $t$;
