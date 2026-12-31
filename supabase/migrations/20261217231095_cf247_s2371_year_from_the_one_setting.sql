-- CF-247 s2371 Year-FromTheOneSetting (approved by name: COORD-S1 release 661 section 6, 31 Dec 2026 23:07; author lane S2-Build-2). Database only.
-- Generic engine: no university, country, amount or year is written here.
--   The year the platform collects is security.d74_reporting_year_v1(): the Melbourne calendar year plus the setting d74.intake_reporting_year_ahead. Twenty-two functions worked it out by themselves instead:
--     thirteen added one to the calendar year, so from 1 January they would ask for, choose or wait for the year after the one we collect, whatever the setting says;
--     nine took the calendar year plus gates.fee_year_ahead, which says how far ahead a fee may be admitted, not which year we collect.
--   All of them now take the one setting. With the setting as it is today every answer is the same as before; when the Platform Admin moves the setting, all of them follow at once.
--   Read and left, because the calendar year is meant: security.adapter_fee_year_setting and public.admin_uni_adapter_fee_year (a university's own fee year may be this year or next), security.intake_evidence_docs_v1 (this year's calendar
--   edition is read before next year's), security.gate_fee_year_tg and public.svc_monitor_route_v1 (how far ahead a fee may be admitted), security.provider_course_whole_fees_v1 (a range that ends next year),
--   security.intake_nearest_start_v1 and its shadow (the next start of a month), security.course_year_in_force_v1, security.intake_coverage_v1 (this year and next side by side).
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, schedule or value. The words of two settings say what they now do; their values stay. Spend: none.
-- Replaces: the twenty-two functions named below, each by exact replacements found once in its live definition (md5 checked before and after)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2371-year-from-the-one-setting-contract.spec.mjs; rolled-back database test supabase/tests/s2371_year_from_the_one_setting.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $edit$
declare f record; r record; d text;
begin
  for f in select * from (values
      ('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', '98bd750a59f244241d77dc63969d390b'),
      ('security.ondemand_run_start_v1(uuid,text,text,numeric,integer)', 'a1fca22a6c7e7dbe11b4f61c8c0a2422'),
      ('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)', '2ba47628c7b645a3e739a125e13fa568'),
      ('security.mdg_source_capture_trg_v1()', 'd6fed36e80c67b7d697d6df17f56b00f'),
      ('public.svc_calendar_refresh_v1(text)', 'ca33532c697d4f3995193dae16b3fcc6'),
      ('security.intake_undated_retire_v1(integer,boolean,text)', 'ac0351f4c0b84252531a18f1bef28f93'),
      ('security.fee_course_pages_enqueue_v1()', '6a22aa57cba7dce06a8f426138f61589'),
      ('security.intake_failure_class_v1(text,text,boolean,text,uuid,integer,integer)', '969ebc2cb266f0024d3f4511dc4515a0'),
      ('public.svc_provider_facts_search_next(integer)', '178b4fdb5e3b31fb32379906ee8bdff5'),
      ('public.svc_monitor_watchlist_v1()', '674f23927d04129a72470f91b0686f0f'),
      ('public.admin_calendar_status_read(jsonb)', 'b287d33ce0ecb41e937c074338afc0ad'),
      ('security.workflow_recipe_trial_v1(uuid)', '0d2e078b91791e2c67383077af3bd5f1'),
      ('public.svc_fee_ai_record(uuid,jsonb,numeric,text)', '912a8e8b811d9d3559fd870e98f37524'),
      ('security.brain_streams_capture_v1(timestamp with time zone)', '621870c35feacbf7a2674d80ca490993'),
      ('security.calendar_gap_sweep_v1()', '872bf13ed5f2e33eefc84508d29927e2'),
      ('security.mapping_completeness_v1(uuid)', '231b67f8744ffd5dd0e3f8dfb4538194'),
      ('security.page_moved_step_v1(bigint,text)', '3aeb0390978c7681c31919119c6cdb83'),
      ('security.page_moved_sweep_v1()', 'bb8a49b1c1eecd1f34f34e6ff3c46237'),
      ('security.small_provider_calendar_submit_v1(uuid)', '7246fe618d67059672bcb967ac6eae7a'),
      ('security.small_provider_fee_rows_v1(uuid)', '0f8c172a2ebdbadae4c9db3940d5be0d'),
      ('security.small_provider_intakes_v1(uuid)', 'cca90763feaaaed1eb0c262804bc2ab7'),
      ('security.small_provider_report_stage_v1(uuid,text,jsonb)', '585c4a2ad9a82eaf854fb681580c708b')) z(sig, live_md5) loop
    if md5(pg_get_functiondef(f.sig::regprocedure)) is distinct from f.live_md5 then raise exception 's2371 pre-flight: % is not the live definition this change reads', f.sig; end if;
  end loop;
  for r in select * from (values
      ('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', $q$extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1);  -- fixed: next year's fees by default$q$,
        $q$security.d74_reporting_year_v1());  -- s2371: the year we collect, from the one setting$q$),
      ('security.ondemand_run_start_v1(uuid,text,text,numeric,integer)', $q$extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1; v_parked timestamptz; v_why text;  -- fixed: next year's fees$q$,
        $q$security.d74_reporting_year_v1(); v_parked timestamptz; v_why text;  -- s2371: the year we collect, from the one setting$q$),
      ('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)', $q$extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1);  -- fixed: next year's fees when the job read none$q$,
        $q$security.d74_reporting_year_v1());  -- s2371: the year we collect, from the one setting, when the job read none$q$),
      ('security.mdg_source_capture_trg_v1()', $q$extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1;  -- fixed: the year roll-over in Australia$q$,
        $q$security.d74_reporting_year_v1();  -- s2371: the year we collect, from the one setting$q$),
      ('public.svc_calendar_refresh_v1(text)', $q$extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1;  -- fixed: the next academic year in Australia$q$,
        $q$security.d74_reporting_year_v1();  -- s2371: the year we collect, from the one setting$q$),
      ('security.intake_undated_retire_v1(integer,boolean,text)', $q$extract(year from (now() at time zone 'Australia/Melbourne'))::integer + 1);$q$,
        $q$security.d74_reporting_year_v1());  -- s2371: the year we collect, from the one setting$q$),
      ('security.fee_course_pages_enqueue_v1()', $q$extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1))  -- fixed: next Melbourne year$q$,
        $q$security.d74_reporting_year_v1()))  -- s2371: the year we collect, from the one setting$q$),
      ('security.intake_failure_class_v1(text,text,boolean,text,uuid,integer,integer)', $q$extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1);  -- fixed: the calendar year in Australia$q$,
        $q$security.d74_reporting_year_v1());  -- s2371: the year we collect, from the one setting$q$),
      ('public.svc_provider_facts_search_next(integer)', $q$(extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1)::text), '{domain}', p.search_domain) end  -- s1553: wording from setting firecrawl.calendar_search_query; {year} is the next Melbourne year$q$,
        $q$security.d74_reporting_year_v1()::text), '{domain}', p.search_domain) end  -- s1553: wording from setting firecrawl.calendar_search_query; {year} is the year we collect (s2371)$q$),
      ('public.svc_monitor_watchlist_v1()', $q$((extract(year from now() at time zone 'Australia/Melbourne'))::int + 1)::text;$q$,
        $q$security.d74_reporting_year_v1()::text;  -- s2371: the year we collect, from the one setting$q$),
      ('public.admin_calendar_status_read(jsonb)', $q$q.edition_year >= extract(year from now() at time zone 'Australia/Melbourne')::int + 1) as approved_next,  -- fixed: the next academic year is the calendar's edition$q$,
        $q$q.edition_year >= security.d74_reporting_year_v1()) as approved_next,  -- s2371: the year we collect, from the one setting$q$),
      ('public.admin_calendar_status_read(jsonb)', $q$(st->>'year')::int >= extract(year from now() at time zone 'Australia/Melbourne')::int + 1 and st->>'date' is not null   -- fixed: the next academic year$q$,
        $q$(st->>'year')::int >= security.d74_reporting_year_v1() and st->>'date' is not null  -- s2371: the year we collect, from the one setting$q$),
      ('security.workflow_recipe_trial_v1(uuid)', $q$(extract(year from now() at time zone 'Australia/Sydney')::integer+1)::text;$q$,
        $q$security.d74_reporting_year_v1()::text;  -- s2371: the year we collect, from the one setting$q$),
      ('public.svc_fee_ai_record(uuid,jsonb,numeric,text)', $q$when e.fee_year = v_year + 1 then 0$q$,
        $q$when e.fee_year = security.d74_reporting_year_v1() then 0$q$),
      ('public.svc_fee_ai_record(uuid,jsonb,numeric,text)', $q$the next year first, then the current year$q$,
        $q$the year we collect first (s2371), then the current year$q$),
      ('security.brain_streams_capture_v1(timestamp with time zone)', $q$security.pipeline_num_v1('gates.fee_year_ahead',1)$q$,
        $q$security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)$q$),
      ('security.calendar_gap_sweep_v1()', $q$extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int$q$,
        $q$security.d74_reporting_year_v1()$q$),
      ('security.mapping_completeness_v1(uuid)', $q$extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int$q$,
        $q$security.d74_reporting_year_v1()$q$),
      ('security.page_moved_step_v1(bigint,text)', $q$extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int$q$,
        $q$security.d74_reporting_year_v1()$q$),
      ('security.page_moved_sweep_v1()', $q$extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int$q$,
        $q$security.d74_reporting_year_v1()$q$),
      ('security.small_provider_calendar_submit_v1(uuid)', $q$extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int$q$,
        $q$security.d74_reporting_year_v1()$q$),
      ('security.small_provider_fee_rows_v1(uuid)', $q$extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int$q$,
        $q$security.d74_reporting_year_v1()$q$),
      ('security.small_provider_intakes_v1(uuid)', $q$extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int$q$,
        $q$security.d74_reporting_year_v1()$q$),
      ('security.small_provider_report_stage_v1(uuid,text,jsonb)', $q$extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int$q$,
        $q$security.d74_reporting_year_v1()$q$)) z(sig, a, b) loop
    d := pg_get_functiondef(r.sig::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2371: the place in % is not found exactly once', r.sig; end if;
    execute replace(d, r.a, r.b);
  end loop;
  for f in select * from (values
      ('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', '1a8398e2919ce574ad07da721434f50f'),
      ('security.ondemand_run_start_v1(uuid,text,text,numeric,integer)', '262bce4903295be1ac2e40f90f473a2c'),
      ('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)', '2897f8570b70116d60d2b723df610aa0'),
      ('security.mdg_source_capture_trg_v1()', 'cd032c89cb72adb119fb75f254b6f1cf'),
      ('public.svc_calendar_refresh_v1(text)', '85e3fbf466ae183ff6aee46b5c1b63d7'),
      ('security.intake_undated_retire_v1(integer,boolean,text)', '353fd07d1554c3fd3016198f1e47714f'),
      ('security.fee_course_pages_enqueue_v1()', '0f5219dcdce0a0af935c0cc7e114191e'),
      ('security.intake_failure_class_v1(text,text,boolean,text,uuid,integer,integer)', '66359680610573892478a3d5f5946f7e'),
      ('public.svc_provider_facts_search_next(integer)', '000f78e7dee237bb88eab98f2340ab53'),
      ('public.svc_monitor_watchlist_v1()', '425d52e74842324e3029126b88154abf'),
      ('public.admin_calendar_status_read(jsonb)', '9dd844a6e6330cdfa4850325f029721e'),
      ('security.workflow_recipe_trial_v1(uuid)', '8424c79bc6939d4126d72d1ed50d86c9'),
      ('public.svc_fee_ai_record(uuid,jsonb,numeric,text)', 'e59945dec8499157687effede1b19793'),
      ('security.brain_streams_capture_v1(timestamp with time zone)', 'e19a5f8a1e3d172dfe34631fc2df3ef2'),
      ('security.calendar_gap_sweep_v1()', 'a09e221de439825a3c1dad19ad26c254'),
      ('security.mapping_completeness_v1(uuid)', '9b8616489d23af247cbacd78de5aa851'),
      ('security.page_moved_step_v1(bigint,text)', '0c5ef781a470931cd8b47c898578e1da'),
      ('security.page_moved_sweep_v1()', '1f79f1c1d6d69d42b6e4db6c14bef3a1'),
      ('security.small_provider_calendar_submit_v1(uuid)', '880632f92ebd18759c0ffc0ea75cfe2d'),
      ('security.small_provider_fee_rows_v1(uuid)', 'adc5c52434206db6da09b12512b6ffc8'),
      ('security.small_provider_intakes_v1(uuid)', '052a754630442fac7da2d6b44207b238'),
      ('security.small_provider_report_stage_v1(uuid,text,jsonb)', '39505aa19fad4a25f9b167fc5ae77e56')) z(sig, new_md5) loop
    if md5(pg_get_functiondef(f.sig::regprocedure)) is distinct from f.new_md5 then raise exception 's2371 read-back: % is not the text this change writes', f.sig; end if;
  end loop;
end $edit$;

update pipeline.platform_toolset_settings
   set label = 'The year we collect: years after this year',
       help = 'The one place for the year the platform collects: the current year (Melbourne time) plus this number. 0 collects this year, 1 collects next year. Every request, reading, search, comparison and report that is not given a year follows it at once.',
       used_by = 'security.d74_reporting_year_v1, read by the on-demand, fee, intake, calendar, monitor and qualification functions; public.portal_scholarships_v1, public.portal_course_scholarships_v1, portal.course_detail_v1 and public.admin_course_field_outcomes_v1 (the year of a value)'
 where toolset_key = 'pipeline' and key = 'd74.intake_reporting_year_ahead';
update pipeline.platform_toolset_settings
   set label = 'Undated intake retirement: year (0 = the year we collect)',
       help = 'An undated intake is retired only where the course has a dated intake in the same month in this year; 0 means the year we collect (setting d74.intake_reporting_year_ahead).'
 where toolset_key = 'pipeline' and key = 'intakes.undated_retire_year';
