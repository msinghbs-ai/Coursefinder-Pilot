-- CF-247 s1541 (S1-Build, 2 Dec 2026; P0 intake recovery assignment 23:20 AEDT, WP0a cron reconciliation).
-- Found (read-only probe, 23:20 to 23:35 AEDT): 139 active cron jobs against the 136 checkpoint. s1538 folded fee-reader and fid-det-sweep into
-- lanes on coverage-lane-dispatch and switched their cron rows off, but left their component register rows 'active' (with a note). The Platform
-- Admin's area resumes at about 21:58 AEDT (Automations, Resume area) switched both cron rows on again: security.admin_automation_control_v1
-- skips only retiring or retired jobs (UR-07). Each job has since run twice a minute (cron and lane). The other three over the checkpoint are the
-- self-pausing idle jobs (boost-extract, coverage-read, coverage-read-2), which switch themselves off when idle.
-- Fix (housekeeping rule, Decision 260): a folded job is marked retiring, replaced by its lane, so no area or single resume can switch it on again
-- (UR-07), and its cron row is switched off again. The cron.unschedule paste file waits for hygiene.retire_after_days (admin docs/paste).
-- Replaces: nothing.
-- Retires: cron jobs fee-reader and fid-det-sweep (component register 'retiring'; lanes fee-reader and fid-det-sweep carry the same commands).
set local lock_timeout = '5s';  -- fixed: lock wait for the guard reads

do $pre$
begin
  if (select count(*) from pipeline.field_execution_registry where lane_code in ('fee-reader', 'fid-det-sweep') and enabled and mode = 'live') <> 2 then
    raise exception 's1541 pre-check: lanes fee-reader and fid-det-sweep are not both live';
  end if;
  if (select count(*) from cron.job where jobname in ('fee-reader', 'fid-det-sweep')) <> 2 then
    raise exception 's1541 pre-check: cron jobs fee-reader and fid-det-sweep not found';
  end if;
  if (select count(*) from pipeline.component_register where kind = 'job' and name in ('fee-reader', 'fid-det-sweep')) <> 2 then
    raise exception 's1541 pre-check: component register rows for fee-reader and fid-det-sweep not found';
  end if;
end $pre$;

create temp table s1541_before on commit drop as
select (select count(*) from cron.job where active) cron_active, (select count(*) from cron.job where active and jobname in ('fee-reader', 'fid-det-sweep')) folded_on;

update pipeline.component_register
   set status = 'retiring', replaced_by = 'lane ' || name || ' (coverage-lane-dispatch)',
       retire_after = current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int,
       note = left(coalesce(note || ' ', '') || 'CF-247 s1541 (2 Dec 2026): retiring, replaced by its lane (folded by s1538); an area resume switched the cron row on again at 21:58 AEDT.', 2000)
 where kind = 'job' and name in ('fee-reader', 'fid-det-sweep');

do $$
declare j record;
begin
  for j in select jobid from cron.job where jobname in ('fee-reader', 'fid-det-sweep') and active loop
    perform cron.alter_job(j.jobid, active := false);
  end loop;
end $$;

do $post$
declare b record;
begin
  select * into b from s1541_before;
  if exists (select 1 from cron.job where jobname in ('fee-reader', 'fid-det-sweep') and active) then
    raise exception 's1541 post-check: a folded cron row is still on';
  end if;
  if (select count(*) from cron.job where active) <> b.cron_active - b.folded_on then
    raise exception 's1541 post-check: active cron count is not the count before less the folded rows';
  end if;
  if (select count(*) from pipeline.component_register where kind = 'job' and name in ('fee-reader', 'fid-det-sweep') and status = 'retiring') <> 2 then
    raise exception 's1541 post-check: register rows are not retiring';
  end if;
end $post$;
