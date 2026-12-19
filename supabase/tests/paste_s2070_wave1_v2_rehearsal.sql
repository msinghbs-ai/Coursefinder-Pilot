-- Rehearsal only (probe branch): PASTE-S2070-WAVE1-RETIREMENT v2 without its own begin/commit, run in the rolled-back harness.
-- PASTE-S2070-WAVE1-RETIREMENT.sql  (version 2, corrected 19 Dec 2026 for PC-V743-AU53-36 20:16 P0 HOLD; version 1 must not be run)
-- CF-247 Housekeeping-LegacyRetirement-Wave1 (Platform Admin instruction 19 Dec 2026 18:42 AEDT, admin #3876; COORD-S1 release 46). Prepared by S1-Build.
-- For the Platform Admin to run in the Supabase SQL editor of project fxcwkweaxjtknorudmwp (never coursefinder-demo), as one transaction.
-- Prerequisites (both met 19 Dec 2026): Pilot s2070 live; the five retired edge functions deleted (Deploy edge functions run 50467289516).
-- Decision 260: drops only by paste file after a usage check. Every check below runs again at execution and stops the whole file if any fails.
-- What changed from version 1 (PC's five points):
--   1. Each object's register row is re-checked at run time: exact name, kind, status retiring and retire_after already passed.
--   2. A caller is excused only when it is itself in this exact drop set (exact signature); any other function, trigger, view, rollup target,
--      admission rule or cron command (active or paused) that names an object stops the file.
--   3. The read-back requires both held jobs (mdg-daily-cycle and course-url-fill) to remain.
--   4. Held until the F7 decision: security.platform_alerts_take_v1(text), security.platform_alerts_confirm_v1(bigint[],boolean,text),
--      security.queue_watch_alerts_take_v1(text,text). The 275 waiting alerts are untouched.
--   5. Nothing is lost without a copy: each dropped function's full definition is archived in archive.retired_function_definitions, and the three
--      tables are moved (not dropped) to schema archive with their rows (aer_v2_eval_cases 50, aer_v2_eval_plans 1, layer4_rule_run_items 0 at
--      19 Dec 2026). Recover a function by running its stored definition; recover a table with alter table archive.<name> set schema pipeline.
-- Scope: unschedule 132 cron jobs; drop 30 functions; move 3 tables to archive.

do $chk$
declare v text;
begin
  -- 1. register identity, status and grace, per object
  select string_agg(x, ', ') into v from unnest(array['adapter-build-readiness', 'adapter-overwrite', 'admin-read-snapshots', 'admin-summary-snapshots-refresh', 'aer-det-sweep', 'aer-machine-admission', 'aer-outcome-register', 'aer-reconcile', 'aer-replay', 'aer-scheduled-read', 'aer-source-discover', 'aer-source-stored-find', 'aer-v2-identity-settle', 'aer-v2-shadow', 'api-usage-rollup', 'boost-benchmark', 'calendar-reread', 'central-find', 'companion-read', 'course-completeness-build', 'course-coverage-build', 'course-coverage-snapshot', 'course-description-machine', 'course-description-stale-retire', 'course-field-source-build', 'course-link-reverse', 'course-link-search', 'course-link-search-worker', 'course-list-read', 'course-relink', 'coursefinder-cf245-enrichment-coverage-snapshot', 'coursefinder-cf245-enrichment-hourly-admin-cache', 'coursefinder-data-quality-overview-refresh', 'coverage-admit', 'coverage-admit-intakes', 'coverage-ai-match', 'coverage-bind', 'coverage-discover', 'coverage-discover-2', 'coverage-find-site', 'coverage-read', 'coverage-read-2', 'coverage-reextract', 'coverage-reidentify', 'credential-read', 'cron-history-retention', 'cron-history-trim', 'data-delivery', 'destination-abs-load', 'destination-climate-load', 'destination-page-facts-load', 'enrich-coverage-snapshot', 'enrich-plan-auto', 'enrich-plan-run', 'entry-matrix-read', 'evidence-filter-options-refresh', 'exit-awards-apply', 'fee-period-settle', 'fee-reader', 'fee-wording-rules', 'fid-det-sweep', 'field-absence-recovery', 'firecrawl-panel-figures', 'host-pages-apply', 'intake-dates-apply', 'intake-rule-b-qualify', 'l4-rule-fee-year-align', 'l4-rule-low-agreement', 'l4-rule-unofficial-source', 'lane-funnel', 'layer2-onboarding-snapshot', 'layer4-auto-admit', 'layer4-link-accept', 'lean-qualify', 'lean-sections-eval', 'link-refresh', 'logo-find', 'onboarding-pilot-snapshot', 'ops-diagnose', 'ops-scorecard', 'page-text', 'policy-add-tests', 'policy-auto-approve', 'process-results', 'programme-discover', 'programme-read', 'progress-snapshot', 'provider-basis-rule-admit', 'provider-calendar-defaults', 'provider-calendar-intakes', 'provider-contact-page', 'provider-description-read', 'provider-description-self-heal', 'provider-english-defaults', 'provider-facts', 'provider-fee-profiles-apply', 'provider-fee-ranges-refresh', 'provider-field-daily', 'provider-priority-refresh', 'provider-rule-admit', 'reread-pilot', 'scholarship-ai-backfill', 'scholarship-ai-extract', 'scholarship-audience', 'scholarship-auto-publish', 'scholarship-course-attribute', 'scholarship-course-attribute-full', 'scholarship-coverage-classify', 'scholarship-coverage-recover', 'scholarship-discover', 'scholarship-discover-refill', 'scholarship-discovery-settle', 'scholarship-eligibility', 'scholarship-fee-alignment', 'scholarship-listing', 'scholarship-listing-accept', 'scholarship-nationality', 'scholarship-publication-review', 'scholarship-read', 'scholarship-recheck', 'scholarship-recheck-queue', 'scholarship-reread-cadence', 'scholarship-scope-auto', 'scholarship-transient-recover', 'settings-backup-daily', 'source-find', 'source-proof-feed', 'stats-15m', 'storage-size-daily', 'toolset-use-daily', 'university-reread-requests', 'worker-outcome-check']) x
   where not exists (select 1 from pipeline.component_register r where r.kind = 'job' and r.name = x and r.status = 'retiring' and r.retire_after < now());
  if v is not null then raise exception 'Stopped (1): jobs not retiring past grace: %', v; end if;
  select string_agg(j.jobname, ', ') into v from cron.job j where j.jobname = any (array['adapter-build-readiness', 'adapter-overwrite', 'admin-read-snapshots', 'admin-summary-snapshots-refresh', 'aer-det-sweep', 'aer-machine-admission', 'aer-outcome-register', 'aer-reconcile', 'aer-replay', 'aer-scheduled-read', 'aer-source-discover', 'aer-source-stored-find', 'aer-v2-identity-settle', 'aer-v2-shadow', 'api-usage-rollup', 'boost-benchmark', 'calendar-reread', 'central-find', 'companion-read', 'course-completeness-build', 'course-coverage-build', 'course-coverage-snapshot', 'course-description-machine', 'course-description-stale-retire', 'course-field-source-build', 'course-link-reverse', 'course-link-search', 'course-link-search-worker', 'course-list-read', 'course-relink', 'coursefinder-cf245-enrichment-coverage-snapshot', 'coursefinder-cf245-enrichment-hourly-admin-cache', 'coursefinder-data-quality-overview-refresh', 'coverage-admit', 'coverage-admit-intakes', 'coverage-ai-match', 'coverage-bind', 'coverage-discover', 'coverage-discover-2', 'coverage-find-site', 'coverage-read', 'coverage-read-2', 'coverage-reextract', 'coverage-reidentify', 'credential-read', 'cron-history-retention', 'cron-history-trim', 'data-delivery', 'destination-abs-load', 'destination-climate-load', 'destination-page-facts-load', 'enrich-coverage-snapshot', 'enrich-plan-auto', 'enrich-plan-run', 'entry-matrix-read', 'evidence-filter-options-refresh', 'exit-awards-apply', 'fee-period-settle', 'fee-reader', 'fee-wording-rules', 'fid-det-sweep', 'field-absence-recovery', 'firecrawl-panel-figures', 'host-pages-apply', 'intake-dates-apply', 'intake-rule-b-qualify', 'l4-rule-fee-year-align', 'l4-rule-low-agreement', 'l4-rule-unofficial-source', 'lane-funnel', 'layer2-onboarding-snapshot', 'layer4-auto-admit', 'layer4-link-accept', 'lean-qualify', 'lean-sections-eval', 'link-refresh', 'logo-find', 'onboarding-pilot-snapshot', 'ops-diagnose', 'ops-scorecard', 'page-text', 'policy-add-tests', 'policy-auto-approve', 'process-results', 'programme-discover', 'programme-read', 'progress-snapshot', 'provider-basis-rule-admit', 'provider-calendar-defaults', 'provider-calendar-intakes', 'provider-contact-page', 'provider-description-read', 'provider-description-self-heal', 'provider-english-defaults', 'provider-facts', 'provider-fee-profiles-apply', 'provider-fee-ranges-refresh', 'provider-field-daily', 'provider-priority-refresh', 'provider-rule-admit', 'reread-pilot', 'scholarship-ai-backfill', 'scholarship-ai-extract', 'scholarship-audience', 'scholarship-auto-publish', 'scholarship-course-attribute', 'scholarship-course-attribute-full', 'scholarship-coverage-classify', 'scholarship-coverage-recover', 'scholarship-discover', 'scholarship-discover-refill', 'scholarship-discovery-settle', 'scholarship-eligibility', 'scholarship-fee-alignment', 'scholarship-listing', 'scholarship-listing-accept', 'scholarship-nationality', 'scholarship-publication-review', 'scholarship-read', 'scholarship-recheck', 'scholarship-recheck-queue', 'scholarship-reread-cadence', 'scholarship-scope-auto', 'scholarship-transient-recover', 'settings-backup-daily', 'source-find', 'source-proof-feed', 'stats-15m', 'storage-size-daily', 'toolset-use-daily', 'university-reread-requests', 'worker-outcome-check']) and j.active;
  if v is not null then raise exception 'Stopped (1): jobs active: %', v; end if;
  select string_agg(x, ', ') into v from unnest(array['public.admin_ai_config(text,jsonb)', 'public.admin_search_pass_read()', 'public.admin_search_pass_start(text)', 'public.admin_toolset_sample_write(text,jsonb)', 'public.admin_toolset_samples_read(uuid)', 'public.layer2_provider_asset_fetch_routes()', 'public.refresh_intelligence_overview(integer)', 'public.scheduler_policies_list_v1(integer,integer,text)', 'public.scheduler_policy_edit_v1(uuid,timestamp with time zone,integer,timestamp with time zone,boolean,text)', 'public.scheduler_policy_run_now_v1(uuid,text)', 'public.svc_calendar_reread_next(integer)', 'public.svc_cf245_capture_coverage_snapshot()', 'public.svc_cf245_refresh_hourly_admin_cache()', 'public.svc_search_pass_bind(uuid)', 'public.svc_toolset_sample_continue(uuid)', 'search.refresh_course_documents_v2(boolean)', 'security.admin_campus_page_fast(jsonb)', 'security.admin_providers_page_v2(integer,integer,text,text,text,text,text,text,text,text,text)', 'security.aer_uniwide_partial_shadow_report_v1()', 'security.aer_uniwide_partial_shadow_v1()', 'security.calendar_default_intakes_apply_v1()', 'security.course_recognition_item_v1(jsonb)', 'security.intake_dates_plan_v1(uuid[],integer)', 'security.intake_dates_plan_v2(uuid[],integer)', 'security.l4_rule_low_agreement_v1()', 'security.link_rollover_claim_v1(integer)', 'security.refresh_intelligence_overview_impl(integer)', 'security.scheduler_policies_list_v1_browser_bridge(integer,integer,text)', 'security.semester_intake_apply_v1(uuid)', 'security.toolset_pass_backlog(text)']) x
   where to_regprocedure(x) is not null and not exists (select 1 from pipeline.component_register r where r.kind = 'function' and r.status = 'retiring' and r.retire_after < now()
           and (r.name = x or r.name = split_part(x, '(', 1)));
  if v is not null then raise exception 'Stopped (1): functions not retiring past grace: %', v; end if;
  select string_agg(x, ', ') into v from unnest(array['pipeline.aer_v2_eval_cases', 'pipeline.aer_v2_eval_plans', 'pipeline.layer4_rule_run_items']) x
   where to_regclass(x) is not null and not exists (select 1 from pipeline.component_register r where r.kind = 'table' and r.name = x and r.status = 'retiring' and r.retire_after < now());
  if v is not null then raise exception 'Stopped (1): tables not retiring past grace: %', v; end if;
  -- 2. callers outside this exact drop set (by exact function oid)
  select string_agg(f.sig || ' <- ' || qn.nspname || '.' || q.proname || '(' || pg_get_function_identity_arguments(q.oid) || ')', '; ') into v
    from (select to_regprocedure(s) foid, s sig, split_part(split_part(s, '(', 1), '.', 2) fn from unnest(array['public.admin_ai_config(text,jsonb)', 'public.admin_search_pass_read()', 'public.admin_search_pass_start(text)', 'public.admin_toolset_sample_write(text,jsonb)', 'public.admin_toolset_samples_read(uuid)', 'public.layer2_provider_asset_fetch_routes()', 'public.refresh_intelligence_overview(integer)', 'public.scheduler_policies_list_v1(integer,integer,text)', 'public.scheduler_policy_edit_v1(uuid,timestamp with time zone,integer,timestamp with time zone,boolean,text)', 'public.scheduler_policy_run_now_v1(uuid,text)', 'public.svc_calendar_reread_next(integer)', 'public.svc_cf245_capture_coverage_snapshot()', 'public.svc_cf245_refresh_hourly_admin_cache()', 'public.svc_search_pass_bind(uuid)', 'public.svc_toolset_sample_continue(uuid)', 'search.refresh_course_documents_v2(boolean)', 'security.admin_campus_page_fast(jsonb)', 'security.admin_providers_page_v2(integer,integer,text,text,text,text,text,text,text,text,text)', 'security.aer_uniwide_partial_shadow_report_v1()', 'security.aer_uniwide_partial_shadow_v1()', 'security.calendar_default_intakes_apply_v1()', 'security.course_recognition_item_v1(jsonb)', 'security.intake_dates_plan_v1(uuid[],integer)', 'security.intake_dates_plan_v2(uuid[],integer)', 'security.l4_rule_low_agreement_v1()', 'security.link_rollover_claim_v1(integer)', 'security.refresh_intelligence_overview_impl(integer)', 'security.scheduler_policies_list_v1_browser_bridge(integer,integer,text)', 'security.semester_intake_apply_v1(uuid)', 'security.toolset_pass_backlog(text)']) s where to_regprocedure(s) is not null) f
    join pg_proc q on q.prosrc ~ ('\m' || f.fn || '\M') and q.oid <> f.foid join pg_namespace qn on qn.oid = q.pronamespace
   where qn.nspname not in ('pg_catalog', 'information_schema')
     and q.oid not in (select to_regprocedure(s) from unnest(array['public.admin_ai_config(text,jsonb)', 'public.admin_search_pass_read()', 'public.admin_search_pass_start(text)', 'public.admin_toolset_sample_write(text,jsonb)', 'public.admin_toolset_samples_read(uuid)', 'public.layer2_provider_asset_fetch_routes()', 'public.refresh_intelligence_overview(integer)', 'public.scheduler_policies_list_v1(integer,integer,text)', 'public.scheduler_policy_edit_v1(uuid,timestamp with time zone,integer,timestamp with time zone,boolean,text)', 'public.scheduler_policy_run_now_v1(uuid,text)', 'public.svc_calendar_reread_next(integer)', 'public.svc_cf245_capture_coverage_snapshot()', 'public.svc_cf245_refresh_hourly_admin_cache()', 'public.svc_search_pass_bind(uuid)', 'public.svc_toolset_sample_continue(uuid)', 'search.refresh_course_documents_v2(boolean)', 'security.admin_campus_page_fast(jsonb)', 'security.admin_providers_page_v2(integer,integer,text,text,text,text,text,text,text,text,text)', 'security.aer_uniwide_partial_shadow_report_v1()', 'security.aer_uniwide_partial_shadow_v1()', 'security.calendar_default_intakes_apply_v1()', 'security.course_recognition_item_v1(jsonb)', 'security.intake_dates_plan_v1(uuid[],integer)', 'security.intake_dates_plan_v2(uuid[],integer)', 'security.l4_rule_low_agreement_v1()', 'security.link_rollover_claim_v1(integer)', 'security.refresh_intelligence_overview_impl(integer)', 'security.scheduler_policies_list_v1_browser_bridge(integer,integer,text)', 'security.semester_intake_apply_v1(uuid)', 'security.toolset_pass_backlog(text)']) s where to_regprocedure(s) is not null);
  if v is not null then raise exception 'Stopped (2): a function outside the drop set names one to be dropped: %', v; end if;
  select string_agg(s, ', ') into v from unnest(array['public.admin_ai_config(text,jsonb)', 'public.admin_search_pass_read()', 'public.admin_search_pass_start(text)', 'public.admin_toolset_sample_write(text,jsonb)', 'public.admin_toolset_samples_read(uuid)', 'public.layer2_provider_asset_fetch_routes()', 'public.refresh_intelligence_overview(integer)', 'public.scheduler_policies_list_v1(integer,integer,text)', 'public.scheduler_policy_edit_v1(uuid,timestamp with time zone,integer,timestamp with time zone,boolean,text)', 'public.scheduler_policy_run_now_v1(uuid,text)', 'public.svc_calendar_reread_next(integer)', 'public.svc_cf245_capture_coverage_snapshot()', 'public.svc_cf245_refresh_hourly_admin_cache()', 'public.svc_search_pass_bind(uuid)', 'public.svc_toolset_sample_continue(uuid)', 'search.refresh_course_documents_v2(boolean)', 'security.admin_campus_page_fast(jsonb)', 'security.admin_providers_page_v2(integer,integer,text,text,text,text,text,text,text,text,text)', 'security.aer_uniwide_partial_shadow_report_v1()', 'security.aer_uniwide_partial_shadow_v1()', 'security.calendar_default_intakes_apply_v1()', 'security.course_recognition_item_v1(jsonb)', 'security.intake_dates_plan_v1(uuid[],integer)', 'security.intake_dates_plan_v2(uuid[],integer)', 'security.l4_rule_low_agreement_v1()', 'security.link_rollover_claim_v1(integer)', 'security.refresh_intelligence_overview_impl(integer)', 'security.scheduler_policies_list_v1_browser_bridge(integer,integer,text)', 'security.semester_intake_apply_v1(uuid)', 'security.toolset_pass_backlog(text)']) s
   where to_regprocedure(s) is not null and (
         exists (select 1 from pg_trigger t where t.tgfoid = to_regprocedure(s))
      or exists (select 1 from pg_depend d where d.refobjid = to_regprocedure(s) and d.classid = 'pg_rewrite'::regclass)
      or exists (select 1 from cron.job j where not (j.jobname = any (array['adapter-build-readiness', 'adapter-overwrite', 'admin-read-snapshots', 'admin-summary-snapshots-refresh', 'aer-det-sweep', 'aer-machine-admission', 'aer-outcome-register', 'aer-reconcile', 'aer-replay', 'aer-scheduled-read', 'aer-source-discover', 'aer-source-stored-find', 'aer-v2-identity-settle', 'aer-v2-shadow', 'api-usage-rollup', 'boost-benchmark', 'calendar-reread', 'central-find', 'companion-read', 'course-completeness-build', 'course-coverage-build', 'course-coverage-snapshot', 'course-description-machine', 'course-description-stale-retire', 'course-field-source-build', 'course-link-reverse', 'course-link-search', 'course-link-search-worker', 'course-list-read', 'course-relink', 'coursefinder-cf245-enrichment-coverage-snapshot', 'coursefinder-cf245-enrichment-hourly-admin-cache', 'coursefinder-data-quality-overview-refresh', 'coverage-admit', 'coverage-admit-intakes', 'coverage-ai-match', 'coverage-bind', 'coverage-discover', 'coverage-discover-2', 'coverage-find-site', 'coverage-read', 'coverage-read-2', 'coverage-reextract', 'coverage-reidentify', 'credential-read', 'cron-history-retention', 'cron-history-trim', 'data-delivery', 'destination-abs-load', 'destination-climate-load', 'destination-page-facts-load', 'enrich-coverage-snapshot', 'enrich-plan-auto', 'enrich-plan-run', 'entry-matrix-read', 'evidence-filter-options-refresh', 'exit-awards-apply', 'fee-period-settle', 'fee-reader', 'fee-wording-rules', 'fid-det-sweep', 'field-absence-recovery', 'firecrawl-panel-figures', 'host-pages-apply', 'intake-dates-apply', 'intake-rule-b-qualify', 'l4-rule-fee-year-align', 'l4-rule-low-agreement', 'l4-rule-unofficial-source', 'lane-funnel', 'layer2-onboarding-snapshot', 'layer4-auto-admit', 'layer4-link-accept', 'lean-qualify', 'lean-sections-eval', 'link-refresh', 'logo-find', 'onboarding-pilot-snapshot', 'ops-diagnose', 'ops-scorecard', 'page-text', 'policy-add-tests', 'policy-auto-approve', 'process-results', 'programme-discover', 'programme-read', 'progress-snapshot', 'provider-basis-rule-admit', 'provider-calendar-defaults', 'provider-calendar-intakes', 'provider-contact-page', 'provider-description-read', 'provider-description-self-heal', 'provider-english-defaults', 'provider-facts', 'provider-fee-profiles-apply', 'provider-fee-ranges-refresh', 'provider-field-daily', 'provider-priority-refresh', 'provider-rule-admit', 'reread-pilot', 'scholarship-ai-backfill', 'scholarship-ai-extract', 'scholarship-audience', 'scholarship-auto-publish', 'scholarship-course-attribute', 'scholarship-course-attribute-full', 'scholarship-coverage-classify', 'scholarship-coverage-recover', 'scholarship-discover', 'scholarship-discover-refill', 'scholarship-discovery-settle', 'scholarship-eligibility', 'scholarship-fee-alignment', 'scholarship-listing', 'scholarship-listing-accept', 'scholarship-nationality', 'scholarship-publication-review', 'scholarship-read', 'scholarship-recheck', 'scholarship-recheck-queue', 'scholarship-reread-cadence', 'scholarship-scope-auto', 'scholarship-transient-recover', 'settings-backup-daily', 'source-find', 'source-proof-feed', 'stats-15m', 'storage-size-daily', 'toolset-use-daily', 'university-reread-requests', 'worker-outcome-check'])) and j.command ~ ('\m' || split_part(split_part(s, '(', 1), '.', 2) || '\M'))
      or exists (select 1 from pipeline.rollup_targets t where t.call_sql ~ ('\m' || split_part(split_part(s, '(', 1), '.', 2) || '\M'))
      or exists (select 1 from pipeline.admission_rules a where a::text ~ ('\m' || split_part(split_part(s, '(', 1), '.', 2) || '\M')));
  if v is not null then raise exception 'Stopped (2): a trigger, view, kept or paused job, rollup target or admission rule names: %', v; end if;
  select string_agg(t || ' <- ' || qn.nspname || '.' || q.proname, '; ') into v from unnest(array['pipeline.aer_v2_eval_cases', 'pipeline.aer_v2_eval_plans', 'pipeline.layer4_rule_run_items']) t
    join pg_proc q on q.prosrc ~ ('\m' || split_part(t, '.', 2) || '\M') join pg_namespace qn on qn.oid = q.pronamespace
   where qn.nspname not in ('pg_catalog', 'information_schema');
  if v is not null then raise exception 'Stopped (2): a function names a table to be moved: %', v; end if;
  if exists (select 1 from unnest(array['pipeline.aer_v2_eval_cases', 'pipeline.aer_v2_eval_plans', 'pipeline.layer4_rule_run_items']) t join pg_constraint k on k.confrelid = to_regclass(t) and k.conrelid <> to_regclass(t)) then raise exception 'Stopped (2): a foreign key points at a table to be moved'; end if;
  if exists (select 1 from unnest(array['pipeline.aer_v2_eval_cases', 'pipeline.aer_v2_eval_plans', 'pipeline.layer4_rule_run_items']) t join pg_depend d on d.refobjid = to_regclass(t) join pg_rewrite rw on rw.oid = d.objid where rw.ev_class <> to_regclass(t)) then raise exception 'Stopped (2): a view reads a table to be moved'; end if;
  -- 4. the F7 interfaces are not in this file
  if exists (select 1 from unnest(array['public.admin_ai_config(text,jsonb)', 'public.admin_search_pass_read()', 'public.admin_search_pass_start(text)', 'public.admin_toolset_sample_write(text,jsonb)', 'public.admin_toolset_samples_read(uuid)', 'public.layer2_provider_asset_fetch_routes()', 'public.refresh_intelligence_overview(integer)', 'public.scheduler_policies_list_v1(integer,integer,text)', 'public.scheduler_policy_edit_v1(uuid,timestamp with time zone,integer,timestamp with time zone,boolean,text)', 'public.scheduler_policy_run_now_v1(uuid,text)', 'public.svc_calendar_reread_next(integer)', 'public.svc_cf245_capture_coverage_snapshot()', 'public.svc_cf245_refresh_hourly_admin_cache()', 'public.svc_search_pass_bind(uuid)', 'public.svc_toolset_sample_continue(uuid)', 'search.refresh_course_documents_v2(boolean)', 'security.admin_campus_page_fast(jsonb)', 'security.admin_providers_page_v2(integer,integer,text,text,text,text,text,text,text,text,text)', 'security.aer_uniwide_partial_shadow_report_v1()', 'security.aer_uniwide_partial_shadow_v1()', 'security.calendar_default_intakes_apply_v1()', 'security.course_recognition_item_v1(jsonb)', 'security.intake_dates_plan_v1(uuid[],integer)', 'security.intake_dates_plan_v2(uuid[],integer)', 'security.l4_rule_low_agreement_v1()', 'security.link_rollover_claim_v1(integer)', 'security.refresh_intelligence_overview_impl(integer)', 'security.scheduler_policies_list_v1_browser_bridge(integer,integer,text)', 'security.semester_intake_apply_v1(uuid)', 'security.toolset_pass_backlog(text)']) s where s ~ '(platform_alerts_take_v1|platform_alerts_confirm_v1|queue_watch_alerts_take_v1)') then raise exception 'Stopped (4): an F7 interface is in the drop set'; end if;
end $chk$;

-- 5. archive copies first
create schema if not exists archive;
comment on schema archive is 'CF-247: objects retired by paste file, kept recoverable (Housekeeping-LegacyRetirement-Wave1 onwards).';
create table if not exists archive.retired_function_definitions (signature text not null, definition text not null, archived_at timestamptz not null default now(), paste text not null);
comment on table archive.retired_function_definitions is 'CF-247: full definitions of functions dropped by a paste file, so each can be recreated by running its definition.';
insert into archive.retired_function_definitions (signature, definition, paste)
select s, pg_get_functiondef(to_regprocedure(s)), 'PASTE-S2070-WAVE1-RETIREMENT v2' from unnest(array['public.admin_ai_config(text,jsonb)', 'public.admin_search_pass_read()', 'public.admin_search_pass_start(text)', 'public.admin_toolset_sample_write(text,jsonb)', 'public.admin_toolset_samples_read(uuid)', 'public.layer2_provider_asset_fetch_routes()', 'public.refresh_intelligence_overview(integer)', 'public.scheduler_policies_list_v1(integer,integer,text)', 'public.scheduler_policy_edit_v1(uuid,timestamp with time zone,integer,timestamp with time zone,boolean,text)', 'public.scheduler_policy_run_now_v1(uuid,text)', 'public.svc_calendar_reread_next(integer)', 'public.svc_cf245_capture_coverage_snapshot()', 'public.svc_cf245_refresh_hourly_admin_cache()', 'public.svc_search_pass_bind(uuid)', 'public.svc_toolset_sample_continue(uuid)', 'search.refresh_course_documents_v2(boolean)', 'security.admin_campus_page_fast(jsonb)', 'security.admin_providers_page_v2(integer,integer,text,text,text,text,text,text,text,text,text)', 'security.aer_uniwide_partial_shadow_report_v1()', 'security.aer_uniwide_partial_shadow_v1()', 'security.calendar_default_intakes_apply_v1()', 'security.course_recognition_item_v1(jsonb)', 'security.intake_dates_plan_v1(uuid[],integer)', 'security.intake_dates_plan_v2(uuid[],integer)', 'security.l4_rule_low_agreement_v1()', 'security.link_rollover_claim_v1(integer)', 'security.refresh_intelligence_overview_impl(integer)', 'security.scheduler_policies_list_v1_browser_bridge(integer,integer,text)', 'security.semester_intake_apply_v1(uuid)', 'security.toolset_pass_backlog(text)']) s where to_regprocedure(s) is not null;

-- cron
select cron.unschedule(jobid) from cron.job where jobname = 'adapter-build-readiness';
select cron.unschedule(jobid) from cron.job where jobname = 'adapter-overwrite';
select cron.unschedule(jobid) from cron.job where jobname = 'admin-read-snapshots';
select cron.unschedule(jobid) from cron.job where jobname = 'admin-summary-snapshots-refresh';
select cron.unschedule(jobid) from cron.job where jobname = 'aer-det-sweep';
select cron.unschedule(jobid) from cron.job where jobname = 'aer-machine-admission';
select cron.unschedule(jobid) from cron.job where jobname = 'aer-outcome-register';
select cron.unschedule(jobid) from cron.job where jobname = 'aer-reconcile';
select cron.unschedule(jobid) from cron.job where jobname = 'aer-replay';
select cron.unschedule(jobid) from cron.job where jobname = 'aer-scheduled-read';
select cron.unschedule(jobid) from cron.job where jobname = 'aer-source-discover';
select cron.unschedule(jobid) from cron.job where jobname = 'aer-source-stored-find';
select cron.unschedule(jobid) from cron.job where jobname = 'aer-v2-identity-settle';
select cron.unschedule(jobid) from cron.job where jobname = 'aer-v2-shadow';
select cron.unschedule(jobid) from cron.job where jobname = 'api-usage-rollup';
select cron.unschedule(jobid) from cron.job where jobname = 'boost-benchmark';
select cron.unschedule(jobid) from cron.job where jobname = 'calendar-reread';
select cron.unschedule(jobid) from cron.job where jobname = 'central-find';
select cron.unschedule(jobid) from cron.job where jobname = 'companion-read';
select cron.unschedule(jobid) from cron.job where jobname = 'course-completeness-build';
select cron.unschedule(jobid) from cron.job where jobname = 'course-coverage-build';
select cron.unschedule(jobid) from cron.job where jobname = 'course-coverage-snapshot';
select cron.unschedule(jobid) from cron.job where jobname = 'course-description-machine';
select cron.unschedule(jobid) from cron.job where jobname = 'course-description-stale-retire';
select cron.unschedule(jobid) from cron.job where jobname = 'course-field-source-build';
select cron.unschedule(jobid) from cron.job where jobname = 'course-link-reverse';
select cron.unschedule(jobid) from cron.job where jobname = 'course-link-search';
select cron.unschedule(jobid) from cron.job where jobname = 'course-link-search-worker';
select cron.unschedule(jobid) from cron.job where jobname = 'course-list-read';
select cron.unschedule(jobid) from cron.job where jobname = 'course-relink';
select cron.unschedule(jobid) from cron.job where jobname = 'coursefinder-cf245-enrichment-coverage-snapshot';
select cron.unschedule(jobid) from cron.job where jobname = 'coursefinder-cf245-enrichment-hourly-admin-cache';
select cron.unschedule(jobid) from cron.job where jobname = 'coursefinder-data-quality-overview-refresh';
select cron.unschedule(jobid) from cron.job where jobname = 'coverage-admit';
select cron.unschedule(jobid) from cron.job where jobname = 'coverage-admit-intakes';
select cron.unschedule(jobid) from cron.job where jobname = 'coverage-ai-match';
select cron.unschedule(jobid) from cron.job where jobname = 'coverage-bind';
select cron.unschedule(jobid) from cron.job where jobname = 'coverage-discover';
select cron.unschedule(jobid) from cron.job where jobname = 'coverage-discover-2';
select cron.unschedule(jobid) from cron.job where jobname = 'coverage-find-site';
select cron.unschedule(jobid) from cron.job where jobname = 'coverage-read';
select cron.unschedule(jobid) from cron.job where jobname = 'coverage-read-2';
select cron.unschedule(jobid) from cron.job where jobname = 'coverage-reextract';
select cron.unschedule(jobid) from cron.job where jobname = 'coverage-reidentify';
select cron.unschedule(jobid) from cron.job where jobname = 'credential-read';
select cron.unschedule(jobid) from cron.job where jobname = 'cron-history-retention';
select cron.unschedule(jobid) from cron.job where jobname = 'cron-history-trim';
select cron.unschedule(jobid) from cron.job where jobname = 'data-delivery';
select cron.unschedule(jobid) from cron.job where jobname = 'destination-abs-load';
select cron.unschedule(jobid) from cron.job where jobname = 'destination-climate-load';
select cron.unschedule(jobid) from cron.job where jobname = 'destination-page-facts-load';
select cron.unschedule(jobid) from cron.job where jobname = 'enrich-coverage-snapshot';
select cron.unschedule(jobid) from cron.job where jobname = 'enrich-plan-auto';
select cron.unschedule(jobid) from cron.job where jobname = 'enrich-plan-run';
select cron.unschedule(jobid) from cron.job where jobname = 'entry-matrix-read';
select cron.unschedule(jobid) from cron.job where jobname = 'evidence-filter-options-refresh';
select cron.unschedule(jobid) from cron.job where jobname = 'exit-awards-apply';
select cron.unschedule(jobid) from cron.job where jobname = 'fee-period-settle';
select cron.unschedule(jobid) from cron.job where jobname = 'fee-reader';
select cron.unschedule(jobid) from cron.job where jobname = 'fee-wording-rules';
select cron.unschedule(jobid) from cron.job where jobname = 'fid-det-sweep';
select cron.unschedule(jobid) from cron.job where jobname = 'field-absence-recovery';
select cron.unschedule(jobid) from cron.job where jobname = 'firecrawl-panel-figures';
select cron.unschedule(jobid) from cron.job where jobname = 'host-pages-apply';
select cron.unschedule(jobid) from cron.job where jobname = 'intake-dates-apply';
select cron.unschedule(jobid) from cron.job where jobname = 'intake-rule-b-qualify';
select cron.unschedule(jobid) from cron.job where jobname = 'l4-rule-fee-year-align';
select cron.unschedule(jobid) from cron.job where jobname = 'l4-rule-low-agreement';
select cron.unschedule(jobid) from cron.job where jobname = 'l4-rule-unofficial-source';
select cron.unschedule(jobid) from cron.job where jobname = 'lane-funnel';
select cron.unschedule(jobid) from cron.job where jobname = 'layer2-onboarding-snapshot';
select cron.unschedule(jobid) from cron.job where jobname = 'layer4-auto-admit';
select cron.unschedule(jobid) from cron.job where jobname = 'layer4-link-accept';
select cron.unschedule(jobid) from cron.job where jobname = 'lean-qualify';
select cron.unschedule(jobid) from cron.job where jobname = 'lean-sections-eval';
select cron.unschedule(jobid) from cron.job where jobname = 'link-refresh';
select cron.unschedule(jobid) from cron.job where jobname = 'logo-find';
select cron.unschedule(jobid) from cron.job where jobname = 'onboarding-pilot-snapshot';
select cron.unschedule(jobid) from cron.job where jobname = 'ops-diagnose';
select cron.unschedule(jobid) from cron.job where jobname = 'ops-scorecard';
select cron.unschedule(jobid) from cron.job where jobname = 'page-text';
select cron.unschedule(jobid) from cron.job where jobname = 'policy-add-tests';
select cron.unschedule(jobid) from cron.job where jobname = 'policy-auto-approve';
select cron.unschedule(jobid) from cron.job where jobname = 'process-results';
select cron.unschedule(jobid) from cron.job where jobname = 'programme-discover';
select cron.unschedule(jobid) from cron.job where jobname = 'programme-read';
select cron.unschedule(jobid) from cron.job where jobname = 'progress-snapshot';
select cron.unschedule(jobid) from cron.job where jobname = 'provider-basis-rule-admit';
select cron.unschedule(jobid) from cron.job where jobname = 'provider-calendar-defaults';
select cron.unschedule(jobid) from cron.job where jobname = 'provider-calendar-intakes';
select cron.unschedule(jobid) from cron.job where jobname = 'provider-contact-page';
select cron.unschedule(jobid) from cron.job where jobname = 'provider-description-read';
select cron.unschedule(jobid) from cron.job where jobname = 'provider-description-self-heal';
select cron.unschedule(jobid) from cron.job where jobname = 'provider-english-defaults';
select cron.unschedule(jobid) from cron.job where jobname = 'provider-facts';
select cron.unschedule(jobid) from cron.job where jobname = 'provider-fee-profiles-apply';
select cron.unschedule(jobid) from cron.job where jobname = 'provider-fee-ranges-refresh';
select cron.unschedule(jobid) from cron.job where jobname = 'provider-field-daily';
select cron.unschedule(jobid) from cron.job where jobname = 'provider-priority-refresh';
select cron.unschedule(jobid) from cron.job where jobname = 'provider-rule-admit';
select cron.unschedule(jobid) from cron.job where jobname = 'reread-pilot';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-ai-backfill';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-ai-extract';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-audience';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-auto-publish';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-course-attribute';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-course-attribute-full';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-coverage-classify';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-coverage-recover';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-discover';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-discover-refill';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-discovery-settle';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-eligibility';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-fee-alignment';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-listing';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-listing-accept';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-nationality';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-publication-review';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-read';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-recheck';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-recheck-queue';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-reread-cadence';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-scope-auto';
select cron.unschedule(jobid) from cron.job where jobname = 'scholarship-transient-recover';
select cron.unschedule(jobid) from cron.job where jobname = 'settings-backup-daily';
select cron.unschedule(jobid) from cron.job where jobname = 'source-find';
select cron.unschedule(jobid) from cron.job where jobname = 'source-proof-feed';
select cron.unschedule(jobid) from cron.job where jobname = 'stats-15m';
select cron.unschedule(jobid) from cron.job where jobname = 'storage-size-daily';
select cron.unschedule(jobid) from cron.job where jobname = 'toolset-use-daily';
select cron.unschedule(jobid) from cron.job where jobname = 'university-reread-requests';
select cron.unschedule(jobid) from cron.job where jobname = 'worker-outcome-check';

-- functions
drop function if exists public.admin_ai_config(text,jsonb);
drop function if exists public.admin_search_pass_read();
drop function if exists public.admin_search_pass_start(text);
drop function if exists public.admin_toolset_sample_write(text,jsonb);
drop function if exists public.admin_toolset_samples_read(uuid);
drop function if exists public.layer2_provider_asset_fetch_routes();
drop function if exists public.refresh_intelligence_overview(integer);
drop function if exists public.scheduler_policies_list_v1(integer,integer,text);
drop function if exists public.scheduler_policy_edit_v1(uuid,timestamp with time zone,integer,timestamp with time zone,boolean,text);
drop function if exists public.scheduler_policy_run_now_v1(uuid,text);
drop function if exists public.svc_calendar_reread_next(integer);
drop function if exists public.svc_cf245_capture_coverage_snapshot();
drop function if exists public.svc_cf245_refresh_hourly_admin_cache();
drop function if exists public.svc_search_pass_bind(uuid);
drop function if exists public.svc_toolset_sample_continue(uuid);
drop function if exists search.refresh_course_documents_v2(boolean);
drop function if exists security.admin_campus_page_fast(jsonb);
drop function if exists security.admin_providers_page_v2(integer,integer,text,text,text,text,text,text,text,text,text);
drop function if exists security.aer_uniwide_partial_shadow_report_v1();
drop function if exists security.aer_uniwide_partial_shadow_v1();
drop function if exists security.calendar_default_intakes_apply_v1();
drop function if exists security.course_recognition_item_v1(jsonb);
drop function if exists security.intake_dates_plan_v1(uuid[],integer);
drop function if exists security.intake_dates_plan_v2(uuid[],integer);
drop function if exists security.l4_rule_low_agreement_v1();
drop function if exists security.link_rollover_claim_v1(integer);
drop function if exists security.refresh_intelligence_overview_impl(integer);
drop function if exists security.scheduler_policies_list_v1_browser_bridge(integer,integer,text);
drop function if exists security.semester_intake_apply_v1(uuid);
drop function if exists security.toolset_pass_backlog(text);

-- tables: moved, not dropped
alter table if exists pipeline.aer_v2_eval_cases set schema archive;
alter table if exists pipeline.aer_v2_eval_plans set schema archive;
alter table if exists pipeline.layer4_rule_run_items set schema archive;

-- component register
update pipeline.component_register set status = 'retired', note = left(coalesce(nullif(note, '') || ' | ', '') || 'Removed by PASTE-S2070-WAVE1-RETIREMENT v2 (Platform Admin); definition or rows kept in schema archive.', 2000)
 where (kind = 'job' and name = any (array['adapter-build-readiness', 'adapter-overwrite', 'admin-read-snapshots', 'admin-summary-snapshots-refresh', 'aer-det-sweep', 'aer-machine-admission', 'aer-outcome-register', 'aer-reconcile', 'aer-replay', 'aer-scheduled-read', 'aer-source-discover', 'aer-source-stored-find', 'aer-v2-identity-settle', 'aer-v2-shadow', 'api-usage-rollup', 'boost-benchmark', 'calendar-reread', 'central-find', 'companion-read', 'course-completeness-build', 'course-coverage-build', 'course-coverage-snapshot', 'course-description-machine', 'course-description-stale-retire', 'course-field-source-build', 'course-link-reverse', 'course-link-search', 'course-link-search-worker', 'course-list-read', 'course-relink', 'coursefinder-cf245-enrichment-coverage-snapshot', 'coursefinder-cf245-enrichment-hourly-admin-cache', 'coursefinder-data-quality-overview-refresh', 'coverage-admit', 'coverage-admit-intakes', 'coverage-ai-match', 'coverage-bind', 'coverage-discover', 'coverage-discover-2', 'coverage-find-site', 'coverage-read', 'coverage-read-2', 'coverage-reextract', 'coverage-reidentify', 'credential-read', 'cron-history-retention', 'cron-history-trim', 'data-delivery', 'destination-abs-load', 'destination-climate-load', 'destination-page-facts-load', 'enrich-coverage-snapshot', 'enrich-plan-auto', 'enrich-plan-run', 'entry-matrix-read', 'evidence-filter-options-refresh', 'exit-awards-apply', 'fee-period-settle', 'fee-reader', 'fee-wording-rules', 'fid-det-sweep', 'field-absence-recovery', 'firecrawl-panel-figures', 'host-pages-apply', 'intake-dates-apply', 'intake-rule-b-qualify', 'l4-rule-fee-year-align', 'l4-rule-low-agreement', 'l4-rule-unofficial-source', 'lane-funnel', 'layer2-onboarding-snapshot', 'layer4-auto-admit', 'layer4-link-accept', 'lean-qualify', 'lean-sections-eval', 'link-refresh', 'logo-find', 'onboarding-pilot-snapshot', 'ops-diagnose', 'ops-scorecard', 'page-text', 'policy-add-tests', 'policy-auto-approve', 'process-results', 'programme-discover', 'programme-read', 'progress-snapshot', 'provider-basis-rule-admit', 'provider-calendar-defaults', 'provider-calendar-intakes', 'provider-contact-page', 'provider-description-read', 'provider-description-self-heal', 'provider-english-defaults', 'provider-facts', 'provider-fee-profiles-apply', 'provider-fee-ranges-refresh', 'provider-field-daily', 'provider-priority-refresh', 'provider-rule-admit', 'reread-pilot', 'scholarship-ai-backfill', 'scholarship-ai-extract', 'scholarship-audience', 'scholarship-auto-publish', 'scholarship-course-attribute', 'scholarship-course-attribute-full', 'scholarship-coverage-classify', 'scholarship-coverage-recover', 'scholarship-discover', 'scholarship-discover-refill', 'scholarship-discovery-settle', 'scholarship-eligibility', 'scholarship-fee-alignment', 'scholarship-listing', 'scholarship-listing-accept', 'scholarship-nationality', 'scholarship-publication-review', 'scholarship-read', 'scholarship-recheck', 'scholarship-recheck-queue', 'scholarship-reread-cadence', 'scholarship-scope-auto', 'scholarship-transient-recover', 'settings-backup-daily', 'source-find', 'source-proof-feed', 'stats-15m', 'storage-size-daily', 'toolset-use-daily', 'university-reread-requests', 'worker-outcome-check']))
    or (kind = 'function' and status = 'retiring' and exists (select 1 from unnest(array['public.admin_ai_config(text,jsonb)', 'public.admin_search_pass_read()', 'public.admin_search_pass_start(text)', 'public.admin_toolset_sample_write(text,jsonb)', 'public.admin_toolset_samples_read(uuid)', 'public.layer2_provider_asset_fetch_routes()', 'public.refresh_intelligence_overview(integer)', 'public.scheduler_policies_list_v1(integer,integer,text)', 'public.scheduler_policy_edit_v1(uuid,timestamp with time zone,integer,timestamp with time zone,boolean,text)', 'public.scheduler_policy_run_now_v1(uuid,text)', 'public.svc_calendar_reread_next(integer)', 'public.svc_cf245_capture_coverage_snapshot()', 'public.svc_cf245_refresh_hourly_admin_cache()', 'public.svc_search_pass_bind(uuid)', 'public.svc_toolset_sample_continue(uuid)', 'search.refresh_course_documents_v2(boolean)', 'security.admin_campus_page_fast(jsonb)', 'security.admin_providers_page_v2(integer,integer,text,text,text,text,text,text,text,text,text)', 'security.aer_uniwide_partial_shadow_report_v1()', 'security.aer_uniwide_partial_shadow_v1()', 'security.calendar_default_intakes_apply_v1()', 'security.course_recognition_item_v1(jsonb)', 'security.intake_dates_plan_v1(uuid[],integer)', 'security.intake_dates_plan_v2(uuid[],integer)', 'security.l4_rule_low_agreement_v1()', 'security.link_rollover_claim_v1(integer)', 'security.refresh_intelligence_overview_impl(integer)', 'security.scheduler_policies_list_v1_browser_bridge(integer,integer,text)', 'security.semester_intake_apply_v1(uuid)', 'security.toolset_pass_backlog(text)']) s where name = s or name = split_part(s, '(', 1)))
    or (kind = 'table' and name = any (array['pipeline.aer_v2_eval_cases', 'pipeline.aer_v2_eval_plans', 'pipeline.layer4_rule_run_items']))
    or (kind = 'edge_function' and name = any (array['toolset-runner', 'layer1-ca-cna-programs', 'layer1-ca-confederation-programs', 'layer1-ca-loyalist-programs']));
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note)
values ('edge_function', 'fc-extract-trial-probe', 'L2 capture', 'Probes', 'One-off probe deployed outside the repository', 'retired', '{}'::text[], 'unknown', 'Deleted by Deploy edge functions run 50467289516 under Housekeeping-LegacyRetirement-Wave1 (Platform Admin 19 Dec 2026 18:42)')
on conflict do nothing;

-- read-back (the transaction commits only if all hold)
do $rb$
begin
  if exists (select 1 from cron.job where jobname = any (array['adapter-build-readiness', 'adapter-overwrite', 'admin-read-snapshots', 'admin-summary-snapshots-refresh', 'aer-det-sweep', 'aer-machine-admission', 'aer-outcome-register', 'aer-reconcile', 'aer-replay', 'aer-scheduled-read', 'aer-source-discover', 'aer-source-stored-find', 'aer-v2-identity-settle', 'aer-v2-shadow', 'api-usage-rollup', 'boost-benchmark', 'calendar-reread', 'central-find', 'companion-read', 'course-completeness-build', 'course-coverage-build', 'course-coverage-snapshot', 'course-description-machine', 'course-description-stale-retire', 'course-field-source-build', 'course-link-reverse', 'course-link-search', 'course-link-search-worker', 'course-list-read', 'course-relink', 'coursefinder-cf245-enrichment-coverage-snapshot', 'coursefinder-cf245-enrichment-hourly-admin-cache', 'coursefinder-data-quality-overview-refresh', 'coverage-admit', 'coverage-admit-intakes', 'coverage-ai-match', 'coverage-bind', 'coverage-discover', 'coverage-discover-2', 'coverage-find-site', 'coverage-read', 'coverage-read-2', 'coverage-reextract', 'coverage-reidentify', 'credential-read', 'cron-history-retention', 'cron-history-trim', 'data-delivery', 'destination-abs-load', 'destination-climate-load', 'destination-page-facts-load', 'enrich-coverage-snapshot', 'enrich-plan-auto', 'enrich-plan-run', 'entry-matrix-read', 'evidence-filter-options-refresh', 'exit-awards-apply', 'fee-period-settle', 'fee-reader', 'fee-wording-rules', 'fid-det-sweep', 'field-absence-recovery', 'firecrawl-panel-figures', 'host-pages-apply', 'intake-dates-apply', 'intake-rule-b-qualify', 'l4-rule-fee-year-align', 'l4-rule-low-agreement', 'l4-rule-unofficial-source', 'lane-funnel', 'layer2-onboarding-snapshot', 'layer4-auto-admit', 'layer4-link-accept', 'lean-qualify', 'lean-sections-eval', 'link-refresh', 'logo-find', 'onboarding-pilot-snapshot', 'ops-diagnose', 'ops-scorecard', 'page-text', 'policy-add-tests', 'policy-auto-approve', 'process-results', 'programme-discover', 'programme-read', 'progress-snapshot', 'provider-basis-rule-admit', 'provider-calendar-defaults', 'provider-calendar-intakes', 'provider-contact-page', 'provider-description-read', 'provider-description-self-heal', 'provider-english-defaults', 'provider-facts', 'provider-fee-profiles-apply', 'provider-fee-ranges-refresh', 'provider-field-daily', 'provider-priority-refresh', 'provider-rule-admit', 'reread-pilot', 'scholarship-ai-backfill', 'scholarship-ai-extract', 'scholarship-audience', 'scholarship-auto-publish', 'scholarship-course-attribute', 'scholarship-course-attribute-full', 'scholarship-coverage-classify', 'scholarship-coverage-recover', 'scholarship-discover', 'scholarship-discover-refill', 'scholarship-discovery-settle', 'scholarship-eligibility', 'scholarship-fee-alignment', 'scholarship-listing', 'scholarship-listing-accept', 'scholarship-nationality', 'scholarship-publication-review', 'scholarship-read', 'scholarship-recheck', 'scholarship-recheck-queue', 'scholarship-reread-cadence', 'scholarship-scope-auto', 'scholarship-transient-recover', 'settings-backup-daily', 'source-find', 'source-proof-feed', 'stats-15m', 'storage-size-daily', 'toolset-use-daily', 'university-reread-requests', 'worker-outcome-check'])) then raise exception 'read-back: a cron row is still scheduled'; end if;
  if exists (select 1 from unnest(array['public.admin_ai_config(text,jsonb)', 'public.admin_search_pass_read()', 'public.admin_search_pass_start(text)', 'public.admin_toolset_sample_write(text,jsonb)', 'public.admin_toolset_samples_read(uuid)', 'public.layer2_provider_asset_fetch_routes()', 'public.refresh_intelligence_overview(integer)', 'public.scheduler_policies_list_v1(integer,integer,text)', 'public.scheduler_policy_edit_v1(uuid,timestamp with time zone,integer,timestamp with time zone,boolean,text)', 'public.scheduler_policy_run_now_v1(uuid,text)', 'public.svc_calendar_reread_next(integer)', 'public.svc_cf245_capture_coverage_snapshot()', 'public.svc_cf245_refresh_hourly_admin_cache()', 'public.svc_search_pass_bind(uuid)', 'public.svc_toolset_sample_continue(uuid)', 'search.refresh_course_documents_v2(boolean)', 'security.admin_campus_page_fast(jsonb)', 'security.admin_providers_page_v2(integer,integer,text,text,text,text,text,text,text,text,text)', 'security.aer_uniwide_partial_shadow_report_v1()', 'security.aer_uniwide_partial_shadow_v1()', 'security.calendar_default_intakes_apply_v1()', 'security.course_recognition_item_v1(jsonb)', 'security.intake_dates_plan_v1(uuid[],integer)', 'security.intake_dates_plan_v2(uuid[],integer)', 'security.l4_rule_low_agreement_v1()', 'security.link_rollover_claim_v1(integer)', 'security.refresh_intelligence_overview_impl(integer)', 'security.scheduler_policies_list_v1_browser_bridge(integer,integer,text)', 'security.semester_intake_apply_v1(uuid)', 'security.toolset_pass_backlog(text)']) s where to_regprocedure(s) is not null) then raise exception 'read-back: a function is still present'; end if;
  if (select count(*) from archive.retired_function_definitions where paste = 'PASTE-S2070-WAVE1-RETIREMENT v2') <> 30 then raise exception 'read-back: not every definition is archived'; end if;
  if exists (select 1 from unnest(array['pipeline.aer_v2_eval_cases', 'pipeline.aer_v2_eval_plans', 'pipeline.layer4_rule_run_items']) t where to_regclass(t) is not null) then raise exception 'read-back: a table is still in pipeline'; end if;
  if exists (select 1 from unnest(array['archive.aer_v2_eval_cases', 'archive.aer_v2_eval_plans', 'archive.layer4_rule_run_items']) t where to_regclass(t) is null) then raise exception 'read-back: a table is missing from archive'; end if;
  if (select count(*) from cron.job where jobname in ('mdg-daily-cycle', 'course-url-fill')) <> 2 then raise exception 'read-back: a held job was removed'; end if;
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security'
        and p.proname in ('platform_alerts_take_v1', 'platform_alerts_confirm_v1', 'queue_watch_alerts_take_v1')) <> 3 then raise exception 'read-back: an F7 interface was removed'; end if;
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'svc_nz_cop_record') < 1
     or to_regproc('public.zoho_v2_export') is null then raise exception 'read-back: a held function was removed'; end if;
end $rb$;


do $done$
begin
  raise exception 'CF-DBTEST-PASSED paste v2 rehearsal: 132 cron unscheduled, 30 functions dropped with definitions archived, 3 tables moved; read-back held';
end $done$;
