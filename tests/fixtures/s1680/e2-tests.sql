-- CF-247 s1680 executed cases. Runs only inside a rolled-back rehearsal after 20261213112000. Every request, flag, setting change and register row rolls back.
create temp table s1680_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare a jsonb; b jsonb; v_req int; v_req0 int; t0 timestamptz;
begin
  insert into s1680_t values (1, 'five rules, the reconciler target (md5, max_age) and its catalogue row',
     (select count(*) from pipeline.recovery_rules) = 5 and exists (select 1 from pipeline.rollup_targets where target_code = 'reconciler' and call_md5 = md5(call_sql) and max_age is not null)
     and exists (select 1 from pipeline.automation_catalogue where jobname = 'reconciler'), '{}'::jsonb);
  select count(*) into v_req0 from search.course_refresh_requests where requested_by = 'reconciler:validator_consumer_stale_refresh';
  t0 := clock_timestamp(); a := security.reconciler_tick_v1();
  select count(*) into v_req from search.course_refresh_requests where requested_by = 'reconciler:validator_consumer_stale_refresh';
  insert into s1680_t values (2, 'a firing applies every rule inside its budget', (a->>'ok')::boolean,
     jsonb_build_object('tick', a, 'ms', round(extract(epoch from clock_timestamp() - t0) * 1000), 'refresh_requests_added', v_req - v_req0));
  b := security.reconciler_tick_v1();
  insert into s1680_t values (3, 'a second firing does not request the same courses again', coalesce((b->'actions'->>'validator_consumer_stale_refresh')::int, 0) = 0, b->'actions');
  insert into s1680_t values (4, 's1679''s release record matches live', (select (verify_result->>'ok')::boolean from pipeline.release_records where release = 's1679'),
     (select verify_result from pipeline.release_records where release = 's1679'));
  insert into pipeline.release_records (release, migration_version, functions) values ('s1680-test', '20261213112000', '{"security.workflow_dispatch_tick_v1()": "00000000"}'::jsonb);
  a := security.reconciler_tick_v1();
  insert into s1680_t values (5, 'a release record that differs from live raises a hard flag', coalesce((a->'actions'->>'release_record_mismatch')::int, 0) = 1
     and exists (select 1 from pipeline.enrichment_flags f where f.entity = 'release' and f.entity_key = 's1680-test' and f.reason_code = 'release_record_mismatch'), a->'actions');
  a := security.workflow_retire_daily_cycle_v1();
  insert into s1680_t values (6, 'mdg-daily-cycle stays while fewer than 2 universities have run end to end', coalesce((a->>'retired')::text, '') in ('false', 'already off'), a);
  -- one university finishing, with the setting at 1 (the rule counts universities, not runs)
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'workflow.retire_daily_cycle_after_universities';
  update pipeline.university_runs set state = 'done', ended_at = now() where id = 'ded2c7b7-f819-459f-b4e6-f1d78b23085c';
  a := security.workflow_retire_daily_cycle_v1();
  insert into s1680_t values (7, 'after the set number of universities finish, the setting goes to 0 and the job is retiring',
     (a->>'retired')::boolean is true and security.pipeline_num_v1('mdg.daily_cycle_on', 1) = 0
     and exists (select 1 from pipeline.component_register c where c.kind = 'job' and c.name = 'mdg-daily-cycle' and c.status = 'retiring' and c.replaced_by = 'workflow-dispatch'), a);
  insert into s1680_t values (8, 'md5', true, jsonb_build_object('reconciler', md5(pg_get_functiondef('security.reconciler_tick_v1()'::regprocedure)),
     'verify', md5(pg_get_functiondef('security.release_verify_v1(text)'::regprocedure)), 'retire', md5(pg_get_functiondef('security.workflow_retire_daily_cycle_v1()'::regprocedure))));
end $t$;
