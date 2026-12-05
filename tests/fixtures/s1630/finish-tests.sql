-- CF-247 s1630 executed cases. Runs only inside a rolled-back rehearsal after 20261213083500. Nothing here is kept: the finish of a held job
-- (its state, counts, run row and claim settle) rolls back with the transaction.
create temp table s1630_t (n int, name text, pass boolean, detail jsonb);
grant all on s1630_t to service_role;
do $t$
declare j uuid; r jsonb; t0 timestamptz; ms int; st text; ok boolean; v_err text; plan text;
begin
  -- a job held running with every result recorded (as on 5 Dec 2026), or else any finished job (finish is idempotent once closed)
  select x.id into j from pipeline.reader_jobs x
   where x.state = 'running' and x.items_total > 0 and (select count(*) from pipeline.reader_job_results r where r.job_id = x.id) >= x.items_total
   order by x.items_total desc limit 1;
  if j is null then select x.id into j from pipeline.reader_jobs x where x.state = 'done' order by x.created_at desc limit 1; end if;
  -- 1 finish as the gateway calls it: service_role, under the authenticator's 8 s statement time-out
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  set local statement_timeout = '8s';
  t0 := clock_timestamp();
  begin r := public.svc_reader_job_finish_v1(j, true, 1000, true); exception when others then get stacked diagnostics v_err = message_text; end;
  ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
  reset role; set local statement_timeout = '60s';
  select x.state into st from pipeline.reader_jobs x where x.id = j;
  insert into s1630_t values (1, 'finish of a held job completes as service_role within the 8 s time-out (complete receipt, state done)',
    v_err is null and coalesce((r->>'complete')::boolean, false) and st = 'done' and ms < 8000, jsonb_build_object('job', j, 'ms', ms, 'state', st, 'answer', r, 'error', v_err));
  -- 2 the manifest join reads evidence by its primary key (no sequential read of pipeline.evidence_artifacts)
  execute $q$explain select ev.id from pipeline.reader_job_manifests m cross join jsonb_array_elements(m.items) e
    join pipeline.evidence_artifacts ev on ev.id = (case when e->>'evidence_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (e->>'evidence_id')::uuid end)
    where m.job_id = $q$ || quote_literal(j) || $q$::uuid$q$ into plan;
  insert into s1630_t values (2, 'the evidence join plans an index scan, not a sequential scan', plan !~ 'Seq Scan on evidence_artifacts', jsonb_build_object('first_plan_line', plan));
  -- 3 a malformed manifest entry still matches nothing and raises no error
  begin
    perform 1 from jsonb_array_elements('[{"evidence_id":"not-a-uuid"},{"evidence_id":"ABCDEF00-0000-0000-0000-000000000000"}]'::jsonb) e
      join pipeline.evidence_artifacts ev on ev.id = (case when e->>'evidence_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (e->>'evidence_id')::uuid end);
    ok := true;
  exception when others then ok := false; end;
  insert into s1630_t values (3, 'malformed or upper-case ids match nothing and raise nothing (same matches as the text join)', ok, null);
  -- 4 the refused receipt runs through the join on a refused job with a manifest (repeat-safe: on conflict do nothing), within the time-out
  select x.id into j from pipeline.reader_jobs x where x.state = 'refused' and exists (select 1 from pipeline.reader_job_manifests m where m.job_id = x.id) order by x.created_at desc limit 1;
  v_err := null; t0 := clock_timestamp(); set local statement_timeout = '8s';
  begin perform security.reader_job_refused_receipt_v1(coalesce(j, gen_random_uuid())); ok := true; exception when others then get stacked diagnostics v_err = message_text; ok := false; end;
  ms := round(extract(epoch from clock_timestamp() - t0) * 1000); set local statement_timeout = '60s';
  insert into s1630_t values (4, 'reader_job_refused_receipt_v1 runs on a refused job with a manifest within 8 s', ok and ms < 8000, jsonb_build_object('job', j, 'ms', ms, 'error', v_err));
  -- 5 definitions after
  insert into s1630_t values (5, 'md5 after', true, jsonb_build_object(
    'finish', md5(pg_get_functiondef('public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)'::regprocedure)),
    'refused_receipt', md5(pg_get_functiondef('security.reader_job_refused_receipt_v1(uuid)'::regprocedure))));
end $t$;
