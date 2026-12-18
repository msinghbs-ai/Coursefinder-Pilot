-- CF-247 s2049 Engine-StreamBBuildPrecheck (Platform Admin approval by name, 18 Dec 2026, Admin #3721 PC-V743-AU53-29).
-- The Stream B read stage (security.small_provider_read_stage_v1) submitted each run's documents pinned to cycle.intended_reader_build. While another
-- build ran, the reader gateway refused every such job before any work: 18 Dec 48 h, 1,694 failed jobs (1,585 refused before work, 109 at the busy-slot
-- limit), 1,024 documents submitted up to 16 times. Now:
--   * security.reader_build_running_v1(): the build of the latest reader job that did work (the same reading the submit step's reuse uses, any route).
--   * Before any submission the stage compares the pinned build with the running one. When they differ it submits nothing and answers
--     status 'wait', reason 'READER_BUILD_NOT_RUNNING' (pinned and running builds in the answer). The reads stay queued; the stage's next normal poll
--     submits them once the pinned build is the running one (automatic recovery, no replay, no new job or schedule).
--   * A read whose job ended without work is held with a distinct reason: READER_SLOT_BUSY (the dispatcher's busy-slot re-queue limit),
--     READER_BUILD_MISMATCH (pinned build not the running one when it ended), else READER_FAILED_BEFORE_WORK; a refusal or stop keeps its own reason.
--   * Unchanged successful reads are not read again: the submit step's existing reuse (PR-A A12: document, evidence hash, route, settings and reader
--     version on the running build) and in-flight reuse (s1881) apply once the pinned build runs. Changed work (a new hash or settings) and failed-read
--     recovery are unchanged.
-- Replaces: security.small_provider_read_stage_v1(uuid, text, jsonb) (live md5 d65f0816b20946f9aae85993f708a3e0; guarded edits)
-- Retires: nothing
create or replace function security.reader_build_running_v1()
returns text language sql stable security definer set search_path to '' as $f$
  -- CF-247 s2049: the build of the latest reader job that did work (items read, not only reused), on any route
  select j.reader_build from pipeline.reader_jobs j
   where j.slot <> '-' and nullif(j.reader_build, 'unknown') is not null and j.items_done > j.items_reused
   order by j.created_at desc limit 1
$f$;
comment on function security.reader_build_running_v1() is 'CF-247 s2049: build of the latest reader job that did work (any route); the Stream B read stage submits only when its pinned build is this one.';
revoke all on function security.reader_build_running_v1() from public, anon, authenticated;

do $g$
declare d text; md text; n int;
  a1 text := $o$declare r pipeline.university_runs; intended text; batch record;$o$;
  a2 text := $o$ max_attempts:=greatest(1,security.pipeline_num_v1('reader.dispatch_max_attempts',1)::int);$o$;
  a3 text := $o$ for batch in with todo as$o$;
  a4 text := $o$   update pipeline.small_provider_reads set job_id=job,state='reading' where run_id=p_run and route=batch.route and evidence_id=any(batch.ids);
 end loop;$o$;
  a5 text := $o$ update pipeline.small_provider_reads x set state='held',reason=coalesce(j.refused,j.stopped_reason,'SIGNED_READER_RESULT_MISSING')
 from pipeline.reader_jobs j where x.run_id=p_run and x.state='reading' and x.job_id=j.id and j.state in ('done','refused','stopped','failed');$o$;
  a6 text := $o$ return jsonb_build_object('status',case when n=done+held and structures_pending=0 then 'done' else 'wait' end,'n_in',n,'n_out',done,'n_held',held,$o$;
begin
  d := pg_get_functiondef('security.small_provider_read_stage_v1(uuid,text,jsonb)'::regprocedure); md := md5(d);
  if md <> 'd65f0816b20946f9aae85993f708a3e0' then raise exception 's2049: small_provider_read_stage_v1 changed (md5 %)', md; end if;
  select count(*) into n from unnest(array[a1, a2, a3, a4, a5, a6]) a(x) where (length(d) - length(replace(d, a.x, ''))) / length(a.x) = 1;
  if n <> 6 then raise exception 's2049: anchors found once: % of 6', n; end if;
  d := replace(d, a1, $o$declare r pipeline.university_runs; intended text; batch record; v_running text; v_defer boolean; /* CF-247 s2049 */$o$);
  d := replace(d, a2, a2 || $o$
 -- CF-247 s2049 Engine-StreamBBuildPrecheck: nothing is submitted while the pinned build is not the running one; the reads wait in the queue
 v_running:=security.reader_build_running_v1(); v_defer:=v_running is distinct from intended;$o$);
  d := replace(d, a3, $o$ if not v_defer then  -- CF-247 s2049
$o$ || a3);
  d := replace(d, a4, a4 || $o$
 end if;  -- CF-247 s2049$o$);
  d := replace(d, a5, $o$ -- CF-247 s2049: a job that ended without work says why: busy-slot limit, build mismatch, or another failure before work
 update pipeline.small_provider_reads x set state='held',reason=coalesce(j.refused,j.stopped_reason,
   case when j.state='failed' and q.last_answer->>'slot_busy_requeue'='limit' then 'READER_SLOT_BUSY'
        when j.state='failed' and j.reader_build is null and coalesce(j.wall_ms,0)=0 and split_part(j.reader_version,'@',2) is distinct from v_running then 'READER_BUILD_MISMATCH'
        when j.state='failed' and j.reader_build is null and coalesce(j.wall_ms,0)=0 then 'READER_FAILED_BEFORE_WORK'
        else 'SIGNED_READER_RESULT_MISSING' end)
 from pipeline.reader_jobs j left join pipeline.reader_dispatch_queue q on q.job_id=j.id
 where x.run_id=p_run and x.state='reading' and x.job_id=j.id and j.state in ('done','refused','stopped','failed');$o$);
  d := replace(d, a6, $o$ return jsonb_build_object('status',case when n=done+held and structures_pending=0 then 'done' else 'wait' end,'n_in',n,'n_out',done,'n_held',held,
 'reason',case when v_defer and n>done+held then 'READER_BUILD_NOT_RUNNING' end,'build',jsonb_build_object('pinned',intended,'running',v_running,'deferred',v_defer),  -- CF-247 s2049$o$);
  execute d;
end $g$;
