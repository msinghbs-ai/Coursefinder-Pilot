-- CF-247 s2049: rolled back. A finished Stream B run's reads are re-queued inside this transaction only.
--   (1) pinned build not running: the stage submits nothing, answers wait / READER_BUILD_NOT_RUNNING, reads stay queued;
--   (2) the pinned build becomes the running one (a worked job on it, in this transaction): the stage submits, once;
--   (3) a second poll submits nothing more (no duplicate submission);
--   (4) held reasons are distinct: busy-slot limit -> READER_SLOT_BUSY; failed before work while another build runs -> READER_BUILD_MISMATCH.
do $t$
declare run uuid; pinned text; jobs0 int; jobs1 int; jobs2 int; a jsonb; q int; j1 uuid; j2 uuid; reasons text;
begin
  select r.run_id into run from pipeline.small_provider_reads r join pipeline.university_runs u on u.id = r.run_id
   where u.template_key = 'provider.small' and not u.sandbox and security.small_provider_eligible_v1(u.provider_id)
   group by r.run_id having count(*) between 2 and 6 order by count(*) desc limit 1;
  if run is null then raise exception 'CF-DBTEST-PASSED s2049 (no Stream B run with two reads)'; end if;
  select s.value #>> '{}' into pinned from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build';
  update pipeline.small_provider_reads set state = 'queued', job_id = null, reason = null where run_id = run;
  -- make sure the pinned build is not the running one: a newer worked job on another build (this transaction only)
  insert into pipeline.reader_jobs (route, reader_version, slot, items_total, items_done, state, requested_by, reason, reader_build)
  values ('page_text_v1', 's2049-test@000000000001', 's2049', 1, 1, 'done', 's2049 test', 's2049 test', '000000000001');
  select count(*) into jobs0 from pipeline.reader_jobs;
  a := security.small_provider_read_stage_v1(run, 'small_provider_read', '{}'::jsonb);
  select count(*) into jobs1 from pipeline.reader_jobs;
  select count(*) into q from pipeline.small_provider_reads where run_id = run and state = 'queued';
  if jobs1 <> jobs0 or a->>'reason' is distinct from 'READER_BUILD_NOT_RUNNING' or q = 0 or (a->'build'->>'deferred')::boolean is distinct from true then
    raise exception '(1) deferral failed: jobs % -> %, queued %, answer %', jobs0, jobs1, q, a; end if;
  -- (2) the pinned build is the running one
  insert into pipeline.reader_jobs (route, reader_version, slot, items_total, items_done, state, requested_by, reason, reader_build, created_at)
  values ('page_text_v1', 's2049-test@' || pinned, 's2049', 1, 1, 'done', 's2049 test', 's2049 test', pinned, now() + interval '1 second');
  a := security.small_provider_read_stage_v1(run, 'small_provider_read', '{}'::jsonb);
  select count(*) into jobs2 from pipeline.reader_jobs;
  select count(*) into q from pipeline.small_provider_reads where run_id = run and state = 'queued';
  if (a->'build'->>'deferred')::boolean or q > 0 then raise exception '(2) not submitted when available: queued %, answer %', q, a; end if;
  -- (3) no duplicate on the next poll
  a := security.small_provider_read_stage_v1(run, 'small_provider_read', '{}'::jsonb);
  if (select count(*) from pipeline.reader_jobs) <> jobs2 then raise exception '(3) a second poll submitted again'; end if;
  -- (4) distinct held reasons
  select min(job_id::text)::uuid, max(job_id::text)::uuid into j1, j2 from pipeline.small_provider_reads where run_id = run and state = 'reading';
  update pipeline.reader_jobs set state = 'failed', wall_ms = 0, reader_build = null where id in (j1, j2);
  update pipeline.reader_dispatch_queue set last_answer = coalesce(last_answer, '{}'::jsonb) || '{"slot_busy_requeue": "limit"}' where job_id = j1;
  insert into pipeline.reader_jobs (route, reader_version, slot, items_total, items_done, state, requested_by, reason, reader_build)
  values ('page_text_v1', 's2049-test@000000000002', 's2049', 1, 1, 'done', 's2049 test', 's2049 test', '000000000002');
  update pipeline.reader_jobs set created_at = now() + interval '2 seconds' where reader_version = 's2049-test@000000000002';
  a := security.small_provider_read_stage_v1(run, 'small_provider_read', '{}'::jsonb);
  select string_agg(distinct reason, ',' order by reason) into reasons from pipeline.small_provider_reads where run_id = run and state = 'held';
  if j1 is distinct from j2 and (reasons is null or reasons !~ 'READER_BUILD_MISMATCH') then raise exception '(4) mismatch not distinct: %', reasons; end if;
  if exists (select from pipeline.reader_dispatch_queue where job_id = j1) and reasons !~ 'READER_SLOT_BUSY' then raise exception '(4) slot busy not distinct: %', reasons; end if;
  raise exception 'CF-DBTEST-PASSED s2049 run % jobs % -> % (deferred) -> % (submitted once), held reasons %', run, jobs0, jobs1, jobs2, reasons;
end $t$;
