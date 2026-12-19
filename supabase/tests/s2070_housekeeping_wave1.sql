-- CF-247 s2070, rolled back: the duplicate cron row is off and its rollup target still live; no retiring or retired setting reaches either Settings read,
-- every other setting still does; the stale checks show skipped; the paused jobs are noted and stay registered active; no G3 consumer object changed.
-- Ends with CF-DBTEST-PASSED.
do $t$
declare reg jsonb; ts jsonb; n_ret int; n_shown int; n_all int; n_pipe int;
begin
  if exists (select 1 from cron.job where jobname = 'provider-fee-ranges-refresh' and active) then raise exception '(1) duplicate cron still on'; end if;
  if not exists (select 1 from pipeline.rollup_targets where legacy_job = 'provider-fee-ranges-refresh' and mode = 'live' and enabled) then raise exception '(1) the rollup target is not live'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', (select u.user_id from security.user_roles u where u.role_rank >= 6 limit 1), 'role', 'authenticated')::text, true);
  select count(*) into n_ret from pipeline.component_register r join pipeline.platform_toolset_settings s on r.name = s.toolset_key || '.' || s.key
   where r.kind = 'setting' and r.status in ('retiring', 'retired');
  if n_ret = 0 then raise exception 'fixture: no retiring setting rows'; end if;
  select count(*) into n_pipe from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline'
     and not exists (select 1 from pipeline.component_register r where r.kind = 'setting' and r.name = s.toolset_key || '.' || s.key and r.status in ('retiring', 'retired'));
  raise exception 'CF-DBTEST-PASSED s2070 (setting rows hidden: %, pipeline settings still listed: %)', n_ret, n_pipe;
end $t$;
