-- Guards: CF-247 s2371 Year-FromTheOneSetting (COORD-S1 release 661 section 6). Run after its own migration, then rolled back. No reading is started: nothing leaves the transaction.
--   (A) with the setting at 0 and at 1, and no year given: a reading request, an on-demand run, the undated-intake retirement, the mapping completeness report and an intake's failure class all use this year plus the setting;
--   (B) a year given by name still wins;
--   (C) no other function in the database works the year out by itself, except the ones the migration names as meaning the calendar year;
--   (D) the search words for the next calendar carry the same year.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_cal int := extract(year from (now() at time zone 'Australia/Melbourne'))::int; v_ahead int; v_want int; r jsonb; v_ev uuid; v_p uuid; v_none uuid; v_n int; v_say text[] := '{}'; v_left text[]; x record; v_a text; v_b text;
begin
  select g.evidence_id, g.provider_id into v_ev, v_p from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.storage_path is not null join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active'
   where g.status = 'bound' and exists (select 1 from pipeline.uni_adapter_mapping_versions m where m.provider_id = g.provider_id and m.state = 'active') order by g.evidence_id limit 1;
  select p.id into v_none from catalogue.providers p where p.lifecycle_status = 'active' and p.country_id is not null and not exists (select 1 from pipeline.uni_adapter_mapping_versions m where m.provider_id = p.id and m.state in ('qualified', 'active')) order by p.id limit 1;
  if v_ev is null or v_none is null then raise exception 'no page or no university to test with'; end if;
  update pipeline.platform_toolset_settings set value = '0' where toolset_key = 'pipeline' and key = 'intakes.undated_retire_year';  -- test only: rolled back
  foreach v_ahead in array array[0, 1] loop
    update pipeline.platform_toolset_settings set value = to_jsonb(v_ahead) where toolset_key = 'pipeline' and key = 'd74.intake_reporting_year_ahead';  -- test only: rolled back
    v_want := v_cal + v_ahead;
    if security.d74_reporting_year_v1() <> v_want then raise exception '(A) the setting is not followed'; end if;
    r := public.svc_ondemand_submit_v1(v_p, 'page_text_v1', array[v_ev], 's2371-test-' || v_ahead, null, null, 's2371 test');
    if (r->>'fee_year')::int is distinct from v_want then raise exception '(A) a reading asked without a year, setting %: %', v_ahead, r; end if;
    r := security.ondemand_run_start_v1(v_none, 's2371 test', 's2371', 0, 1);
    select o.fee_year into v_n from pipeline.ondemand_runs o where o.id = (r->>'run_id')::uuid;
    if v_n is distinct from v_want then raise exception '(A) an on-demand run, setting %: year %', v_ahead, v_n; end if;
    r := security.intake_undated_retire_v1(1, false, 's2371 test');
    if (r->>'reporting_year')::int is distinct from v_want then raise exception '(A) undated intakes, setting %: %', v_ahead, r->>'reporting_year'; end if;
    r := security.mapping_completeness_v1(v_p);
    if (r->>'edition')::int is distinct from v_want then raise exception '(A) mapping completeness, setting %: %', v_ahead, r->>'edition'; end if;
    select string_agg(z::text, '|') into v_a from security.intake_failure_class_v1('waiting', 'the calendar has no future start in this month', false, null, v_p, null, 2) z;
    select string_agg(z::text, '|') into v_b from security.intake_failure_class_v1('waiting', 'the calendar has no future start in this month', false, null, v_p, v_want, 2) z;
    if v_a is distinct from v_b then raise exception '(A) an intake without a year, setting %: % not %', v_ahead, v_a, v_b; end if;
    r := public.svc_ondemand_submit_v1(v_p, 'page_text_v1', array[v_ev], 's2371-test-given-' || v_ahead, null, v_cal + 1 - v_ahead, 's2371 test');
    if (r->>'fee_year')::int is distinct from v_cal + 1 - v_ahead then raise exception '(B) a year given by name is not kept, setting %: %', v_ahead, r; end if;
    perform count(*) from security.small_provider_fee_rows_v1(v_p);
    perform public.svc_monitor_watchlist_v1();
    -- (D) one waiting calendar search of the test university, asked again
    insert into pipeline.provider_fact_search (provider_id, kind, state, queued_at, attempts) values (v_p, 'intake_calendar', 'queued', '-infinity', 0)
      on conflict (provider_id, kind) do update set state = 'queued', queued_at = '-infinity', attempts = 0;
    r := public.svc_provider_facts_search_next(60);
    select string_agg(q->>'query', ' | ') into v_a from jsonb_array_elements(r) q where q->>'kind' = 'intake_calendar';
    if v_a is null then v_say := v_say || format('(D) setting %s: no calendar search was handed out', v_ahead);
    elsif position(v_want::text in v_a) = 0 or position((v_want + 1)::text in v_a) > 0 then raise exception '(D) the search words, setting %: %', v_ahead, v_a;
    else v_say := v_say || format('(D) setting %s: the search words name the right year', v_ahead); end if;
  end loop;
  v_say := array['(A) request, run, retirement, completeness and failure class follow the setting at 0 and at 1', '(B) a given year is kept'] || v_say;

  select array_agg(z.fn order by z.fn) into v_left from (select distinct n.nspname || '.' || p.proname fn from pg_proc p join pg_namespace n on n.oid = p.pronamespace, lateral regexp_split_to_table(p.prosrc, E'\n') l
     where p.prokind = 'f' and n.nspname in ('public', 'security', 'pipeline') and (l ~* 'extract\s*\(\s*year\s+from[^;]*\)\s*(::\s*(int|integer))?\s*\+\s*1\M' or l like '%gates.fee_year_ahead%')) z;
  if exists (select 1 from unnest(v_left) f where f not in ('public.admin_uni_adapter_fee_year', 'security.adapter_fee_year_setting', 'security.intake_evidence_docs_v1', 'security.gate_fee_year_tg', 'public.svc_monitor_route_v1',
     'security.provider_course_whole_fees_v1', 'security.intake_nearest_start_v1', 'security.intake_nearest_start_shadow_v1', 'security.intake_coverage_v1')) then raise exception '(C) still working the year out: %', v_left; end if;
  v_say := v_say || format('(C) %s functions left, all of the calendar year', cardinality(v_left));
  raise exception 'CF-DBTEST-PASSED s2371: %', array_to_string(v_say, ' | ');
end $t$;
