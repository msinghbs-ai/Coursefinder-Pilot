-- CF-247 s1652 executed cases. Runs only inside a rolled-back rehearsal after 20261213098500. Every mask and burst change here rolls back.
create temp table s1652_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare r jsonb; d0 int; d1 int; p0 int; p1 int; ok boolean;
begin
  select count(*) into d0 from pipeline.entity_completeness where domain in ('fees', 'intakes') and dirty_mask <> 0;
  select count(*) into p0 from pipeline.mdg_burst_cohort c join pipeline.mdg_bursts b on b.id = c.burst_id where b.state = 'draining' and c.state = 'pending';
  r := security.mdg_evaluate_tick_v1();
  select count(*) into d1 from pipeline.entity_completeness where domain in ('fees', 'intakes') and dirty_mask <> 0;
  select count(*) into p1 from pipeline.mdg_burst_cohort c join pipeline.mdg_bursts b on b.id = c.burst_id where b.state = 'draining' and c.state = 'pending';
  insert into s1652_t values (1, 'a run settles dirty keys of both domains (fewer dirty after it)', (r->>'ok')::boolean and d1 < d0
    and (r->'fees'->>'examined')::int > 0 and (r->'intakes'->>'examined')::int > 0, jsonb_build_object('dirty_before', d0, 'dirty_after', d1, 'fees', r->'fees', 'intakes', r->'intakes'));
  insert into s1652_t values (2, 'every admitted cycle is stepped; pending keys of draining bursts do not rise', jsonb_typeof(r->'cycles_stepped') = 'array'
    and jsonb_array_length(r->'cycles_stepped') = (select count(*) from pipeline.mdg_cycles where state = 'admitted') + (select count(*) from jsonb_array_elements(r->'cycles_stepped') x where (x->'step'->>'ended')::boolean)
    and p1 <= p0, jsonb_build_object('pending_before', p0, 'pending_after', p1, 'stepped', r->'cycles_stepped'));
  ok := exists (select 1 from cron.job where jobname = 'mdg-evaluate' and active and command = 'select security.mdg_evaluate_tick_v1();')
        and exists (select 1 from pipeline.automation_catalogue where jobname = 'mdg-evaluate');
  insert into s1652_t values (3, 'job scheduled and catalogued; grants owner and service_role only', ok
    and (select proacl::text from pg_proc where oid = 'security.mdg_evaluate_tick_v1()'::regprocedure) = '{postgres=X/postgres,service_role=X/postgres}',
    jsonb_build_object('md5', md5(pg_get_functiondef('security.mdg_evaluate_tick_v1()'::regprocedure))));
end $t$;
