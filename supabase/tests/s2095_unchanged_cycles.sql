-- CF-247 s2095 unchanged evidence is not a failed read (COORD-S1 release 88), rolled back. Cycles are picked at run time (no fixed id):
--   (1) a cycle whose every cohort key was routed UNCHANGED_EVIDENCE and that has no job, set back to reading: it ends admitted (then ended by the step when its bursts drain), c23 passed,
--       all its unchanged keys counted, no stop;
--   (2) the s2077 control: a cycle with a key that is not unchanged (READY) and no job, set back to reading: it is still held NO_READ_RESULT;
--   (3) the s2077 control: an all-unchanged cohort that names a job id with no job row is not taken as unchanged (held, receipt incomplete).
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_unch uuid; v_mixed uuid; v_n int; r jsonb; y record;
begin
  -- (1) all unchanged, no job
  select c.id into v_unch from pipeline.mdg_cycles c
   where jsonb_array_length(coalesce(c.jobs, '[]'::jsonb)) = 0 and c.sources <> '{}'::jsonb
     and not exists (select 1 from jsonb_each_text(c.sources) z where z.key not like '%:UNCHANGED_EVIDENCE')
     and (select count(*) from pipeline.mdg_burst_cohort b where b.burst_id in ((c.bursts->'fees'->>'burst_id')::uuid, (c.bursts->'intakes'->>'burst_id')::uuid))
         = (select sum(z.value::int) from jsonb_each_text(c.sources) z)
   order by c.started_at desc limit 1;
  if v_unch is null then raise exception 'test setup: no all-unchanged cycle'; end if;
  select sum(z.value::int) into v_n from pipeline.mdg_cycles c, jsonb_each_text(c.sources) z where c.id = v_unch;
  update pipeline.mdg_cycles set state = 'reading', report = report - 'stop' - 'c23' - 'closed' where id = v_unch;
  r := security.mdg_cycle_admit_v1(v_unch);
  select * into y from pipeline.mdg_cycles where id = v_unch;
  if y.state not in ('admitted', 'ended') or (y.report->>'unchanged')::int <> v_n or (y.report->'c23'->>'passed')::boolean is not true or y.report->>'stop' is not null then
    raise exception 'an all-unchanged cycle did not end unchanged: % / %', y.state, y.report - 'modules';
  end if;

  -- (2) a READY key with no job: still a failed read
  select c.id into v_mixed from pipeline.mdg_cycles c
   where jsonb_array_length(coalesce(c.jobs, '[]'::jsonb)) = 0
     and exists (select 1 from jsonb_each_text(c.sources) z where z.key like '%:READY' and z.value::int > 0)
   order by c.started_at desc limit 1;
  if v_mixed is null then raise exception 'test setup: no cycle with a READY key and no job'; end if;
  update pipeline.mdg_cycles set state = 'reading', report = report - 'stop' - 'c23' - 'closed' where id = v_mixed;
  r := security.mdg_cycle_admit_v1(v_mixed);
  select * into y from pipeline.mdg_cycles where id = v_mixed;
  if y.state <> 'held' or y.report->>'stop' not like 'HELD:NO_READ_RESULT%' then
    raise exception 'a READY key with no job was not held NO_READ_RESULT: % / %', y.state, y.report->>'stop';
  end if;

  -- (3) all unchanged but a job id with no job row: not unchanged
  update pipeline.mdg_cycles set state = 'reading', report = report - 'stop' - 'c23' - 'unchanged', jobs = jsonb_build_array(gen_random_uuid()::text) where id = v_unch;
  r := security.mdg_cycle_admit_v1(v_unch);
  select * into y from pipeline.mdg_cycles where id = v_unch;
  if y.state <> 'held' or y.report->>'unchanged' is not null then
    raise exception 'a cycle naming a missing job was taken as unchanged: % / %', y.state, y.report->>'stop';
  end if;

  raise exception 'CF-DBTEST-PASSED s2095: an all-unchanged cycle ends unchanged; a READY key with no job and a missing job still fail';
end $t$;
