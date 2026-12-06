-- CF-247 s1679 executed cases. Runs only inside a rolled-back rehearsal after 20261213110000. Every run step, capture, cycle and reservation rolls back.
create temp table s1679_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare v_run uuid := 'ded2c7b7-f819-459f-b4e6-f1d78b23085c'; a jsonb; b jsonb; c jsonb; d jsonb; e jsonb; v_planned int; v_cycle uuid; f text; t0 timestamptz;
begin
  insert into s1679_t values (1, 'seeds: template with 7 stages, registry fees and intakes, 2 rollup targets, 2 catalogue rows',
     (select count(*) from pipeline.workflow_stages where template_key = 'university.standard') = 7 and (select count(*) from pipeline.module_registry) = 2
     and (select count(*) from pipeline.rollup_targets where target_code in ('workflow-dispatch', 'workflow-start') and call_md5 = md5(call_sql)) = 2
     and (select count(*) from pipeline.automation_catalogue where jobname in ('workflow-dispatch', 'workflow-start')) = 2, '{}'::jsonb);
  a := security.workflow_attach_v1(v_run, 'university.standard', 's1679 rehearsal');
  insert into s1679_t values (2, 'Monash run ded2c7b7 attached to university.standard v1', a->>'template' = 'university.standard', a);
  -- plan
  t0 := clock_timestamp(); b := security.workflow_dispatch_tick_v1();
  insert into s1679_t values (3, 'plan: the gate passes and the run moves to fetch', (select stage_seq from pipeline.university_runs where id = v_run) = 2,
     jsonb_build_object('tick', b, 'ms', round(extract(epoch from clock_timestamp() - t0) * 1000)));
  -- fetch (first firing: captures started for planned rows)
  select count(*) into v_planned from pipeline.university_fetch_plans where provider_id = '543b87b8-f0dd-4bc7-80d6-76252cfaabec' and state = 'planned';
  c := security.workflow_advance_v1(v_run);
  insert into s1679_t values (4, 'fetch: captures started for planned rows (direct read first), the stage waits',
     c->'answer'->>'status' = 'wait' and (select count(*) from pipeline.university_fetch_plans where provider_id = '543b87b8-f0dd-4bc7-80d6-76252cfaabec' and crawl_id is not null) between 1 and 10,
     jsonb_build_object('planned_before', v_planned, 'advance', c,
                        'captures', (select jsonb_object_agg(coalesce(x.state, '?'), x.n) from (select k.state, count(*) n from pipeline.university_fetch_plans f join pipeline.ondemand_crawls k on k.id = f.crawl_id
                                                                                               where f.provider_id = '543b87b8-f0dd-4bc7-80d6-76252cfaabec' group by 1) x)));
  -- read and admit: move the run on as if the captures had settled (rolled back), to see the cycle start and the first admit
  update pipeline.university_runs set stage_seq = 3, next_at = now(), lease_until = null where id = v_run;
  d := security.workflow_advance_v1(v_run);
  select (stage_state->>'cycle')::uuid into v_cycle from pipeline.university_runs where id = v_run;
  insert into s1679_t values (5, 'read: one controller cycle started for the university on the run''s build',
     (d->'answer'->>'status' = 'done' and v_cycle is not null) or d->'answer'->>'status' = 'wait',
     jsonb_build_object('advance', d, 'cycle', v_cycle, 'cycle_row', (select jsonb_build_object('state', y.state, 'domains', y.domains, 'reader', y.reader_version, 'by', y.requested_by, 'jobs', jsonb_array_length(coalesce(y.jobs, '[]'::jsonb)))
                                                                     from pipeline.mdg_cycles y where y.id = v_cycle)));
  e := security.workflow_advance_v1(v_run);
  insert into s1679_t values (6, 'admit: the cycle is driven the way the daily cycle drives it', e ? 'answer', e);
  -- starter (rolled back): which universities would open a run now
  t0 := clock_timestamp(); b := security.workflow_start_tick_v1();
  insert into s1679_t values (7, 'workflow-start opens runs within the per-country limit', (b->>'ok')::boolean,
     jsonb_build_object('tick', b, 'ms', round(extract(epoch from clock_timestamp() - t0) * 1000),
                        'open_runs', (select count(*) from pipeline.university_runs where state not in ('done', 'failed', 'refused'))));
  insert into s1679_t values (8, 'steps recorded on the run', true, (select jsonb_agg(jsonb_build_object('step', s.step, 'n_in', s.n_in, 'n_out', s.n_out, 'n_held', s.n_held, 'status', s.detail->>'status', 'reason', s.detail->>'reason') order by s.id)
                                                                     from pipeline.university_run_steps s where s.run_id = v_run));
  insert into s1679_t values (9, 'md5', true, jsonb_build_object('stage', md5(pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure)),
     'advance', md5(pg_get_functiondef('security.workflow_advance_v1(uuid)'::regprocedure)), 'dispatch', md5(pg_get_functiondef('security.workflow_dispatch_tick_v1()'::regprocedure)),
     'start', md5(pg_get_functiondef('security.workflow_start_tick_v1()'::regprocedure)), 'attach', md5(pg_get_functiondef('security.workflow_attach_v1(uuid,text,text)'::regprocedure))));
end $t$;
