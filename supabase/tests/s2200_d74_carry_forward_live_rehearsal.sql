-- CF-247 s2200 D74-CarryForwardPerModule (COORD-S1 release 253 §1), rolled back: the new carry run on the live versions waiting for the confirmed
-- build, with the number of universities whose fee and intake modules are runnable on that build (security.mdg_cycle_module_plan_v1) before and
-- after. The s1830 automatic re-qualification is held to 0 in this transaction (setting batch.mapping_auto_requalify, changed and rolled back) so
-- the measurement shows the carry alone. Nothing is kept: every row written here is rolled back. No temporary objects.
-- Ends with CF-DBTEST-PASSED and the counts.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_build text; r jsonb; v_carried int := 0; v_checked int := 0; v_mods jsonb := '{}'::jsonb; v_held jsonb := '{}'::jsonb;
        b_f int; b_i int; a_f int; a_i int; v_n int; e jsonb; k text;
begin
  select s.value #>> '{}' into v_build from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build';
  select count(*) filter (where pl->>'fees' is not null), count(*) filter (where pl->>'intakes' is not null), count(*) into b_f, b_i, v_n
    from (select security.mdg_cycle_module_plan_v1(p.provider_id, v_build) pl from (select distinct provider_id from pipeline.mapping_module_state where active_version is not null) p) x;
  update pipeline.platform_toolset_settings set value = '0'::jsonb where toolset_key = 'pipeline' and key = 'batch.mapping_auto_requalify';
  r := security.mapping_qualification_carry_forward_v1(500);  -- fixed: every waiting version in one rolled-back call
  v_carried := coalesce((r->>'carried')::int, 0); v_checked := coalesce((r->>'checked')::int, 0);
  for e in select x from jsonb_array_elements(coalesce(r->'versions', '[]'::jsonb)) x loop
    for k in select jsonb_array_elements_text(coalesce(e->'modules', '[]'::jsonb)) loop v_mods := v_mods || jsonb_build_object(k, coalesce((v_mods->>k)::int, 0) + 1); end loop;
    if e ? 'receipt' then
      for k in select h || ': ' || left(coalesce(e->'receipt'->h->>'why', '?'), 90) from jsonb_array_elements_text(coalesce(e->'held', '[]'::jsonb)) h loop
        v_held := v_held || jsonb_build_object(k, coalesce((v_held->>k)::int, 0) + 1); end loop;
    elsif e->>'why' is not null then
      k := 'version: ' || left(e->>'why', 90);
      v_held := v_held || jsonb_build_object(k, coalesce((v_held->>k)::int, 0) + 1);
    end if;
  end loop;
  select count(*) filter (where pl->>'fees' is not null), count(*) filter (where pl->>'intakes' is not null) into a_f, a_i
    from (select security.mdg_cycle_module_plan_v1(p.provider_id, v_build) pl from (select distinct provider_id from pipeline.mapping_module_state where active_version is not null) p) x;
  raise exception 'CF-DBTEST-PASSED s2200 live rehearsal: build % · universities % · fees runnable % -> % · intakes runnable % -> % · versions checked % carried % · modules carried % · held reasons %',
    v_build, v_n, b_f, a_f, b_i, a_i, v_checked, v_carried, v_mods, v_held;
end $t$;
