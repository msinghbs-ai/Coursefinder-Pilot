-- CF-247 s1539 (S1-Build, 2 Dec 2026 21:25 AEDT; found in the s1538 live check). A maintenance pause ("testing DB load", 20:58 AEDT) was in
-- effect when s1538 folded fee-reader and fid-det-sweep into lanes. pipeline.resume_from_maintenance switches every job of the pause's snapshot
-- back on unless it is missing, retiring or retired, so on resume it would have switched those two cron rows on again and each job would run
-- twice (cron and lane). The two snapshot rows of the open window were marked left off at 21:16 AEDT (recorded in admin_control_events).
-- This change makes the rule general: a job whose work a live lane or rule now dispatches (security.job_dispatched_v1) is left off on resume
-- and reported as left_off_dispatched. Nothing else in the pause or resume changes.
-- Replaces: pipeline.resume_from_maintenance (dispatched jobs are left off).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replacement

do $$
declare d text := pg_get_functiondef('pipeline.resume_from_maintenance()'::regprocedure); v text; i int;
        o text[] := array[
$o1$v_missing jsonb := '[]'::jsonb; v_retired jsonb := '[]'::jsonb;$o1$,
$o2$    elsif v_active then$o2$,
$o3$'left_off_retired', v_retired,$o3$];
        n text[] := array[
$n1$v_missing jsonb := '[]'::jsonb; v_retired jsonb := '[]'::jsonb; v_dispatched jsonb := '[]'::jsonb;$n1$,
$n2$    elsif security.job_dispatched_v1(r.name) is not null then
      v_dispatched := v_dispatched || to_jsonb(r.name);  -- s1539: a live lane or rule runs this job's work; its cron row stays off
      update pipeline.maintenance_job_snapshot set restored_at = now(), restore_note = 'dispatched by ' || security.job_dispatched_v1(r.name) || ': left off' where id = r.id;
    elsif v_active then$n2$,
$n3$'left_off_retired', v_retired, 'left_off_dispatched', v_dispatched,$n3$];
begin
  if md5(d) <> 'ed389d68c994079cd9fc00104befc6f3' then
    raise exception 's1539: pipeline.resume_from_maintenance differs from the definition this change edits (md5 %)', md5(d);
  end if;
  v := d;
  for i in 1 .. 3 loop
    if (length(v) - length(replace(v, o[i], ''))) / length(o[i]) <> 1 then raise exception 's1539: fragment % does not occur exactly once', i; end if;
    v := replace(v, o[i], n[i]);
  end loop;
  execute v;
  if position('left_off_dispatched' in pg_get_functiondef('pipeline.resume_from_maintenance()'::regprocedure)) = 0 then raise exception 's1539: edit missing'; end if;
  raise notice 's1539 resume md5 %', md5(pg_get_functiondef('pipeline.resume_from_maintenance()'::regprocedure));
end $$;
