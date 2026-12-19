-- CF-247 s2070, rolled back: the duplicate cron row is off and its rollup target still live; no retiring or retired setting reaches either Settings read,
-- the other settings still do; the stale checks show skipped; the paused jobs are noted and stay registered active. Ends with CF-DBTEST-PASSED.
do $t$
declare uid uuid; reg jsonb; ts jsonb; shown text[]; hidden text[]; n int;
begin
  if exists (select 1 from cron.job where jobname = 'provider-fee-ranges-refresh' and active) then raise exception '(1) duplicate cron still on'; end if;
  if not exists (select 1 from pipeline.rollup_targets where legacy_job = 'provider-fee-ranges-refresh' and mode = 'live' and enabled) then raise exception '(1) the rollup target is not live'; end if;
  select ur.user_id into uid from security.user_roles ur join security.roles r on r.code = ur.role_code
   where coalesce(r.access_rank, r.rank) >= 6 and r.status = 'active' and (ur.expires_at is null or ur.expires_at > now()) limit 1;
  if uid is null then raise exception 'fixture: no Platform Admin user'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
  reg := public.admin_settings_register_read();
  ts := public.admin_toolsets_read();
  shown := array(select 'pipeline.' || (x->>'key') from jsonb_array_elements(reg->'sections') s, jsonb_array_elements(s->'settings') x
           union all select (t->>'key') || '.' || (x->>'key') from jsonb_array_elements(ts->'toolsets') t, jsonb_array_elements(t->'settings') x);
  hidden := array(select r.name from pipeline.component_register r join pipeline.platform_toolset_settings s on r.name = s.toolset_key || '.' || s.key
                   where r.kind = 'setting' and r.status in ('retiring', 'retired'));
  if cardinality(hidden) = 0 then raise exception 'fixture: no retiring setting rows'; end if;
  if shown && hidden then raise exception '(2) a retiring setting is still shown: %', (select array_agg(x) from unnest(shown) x where x = any (hidden)); end if;
  select count(*) into n from pipeline.platform_toolset_settings s
   where not (s.toolset_key || '.' || s.key = any (hidden)) and exists (select 1 from pipeline.platform_toolsets t where t.key = s.toolset_key or s.toolset_key = 'pipeline')
     and not (s.toolset_key || '.' || s.key = any (shown));
  if n > 0 then raise exception '(2) % other settings disappeared', n; end if;
  if exists (select 1 from pipeline.platform_health_checks where key in ('queue_watch', 'aer') and status <> 'skipped') then raise exception '(3) stale checks still shown'; end if;
  if exists (select 1 from pipeline.component_register r join cron.job j on j.jobname = r.name where r.kind = 'job' and not j.active and r.status = 'active' and coalesce(r.note, '') not like '%s2070 classification%') then
    raise exception '(4) a paused job is not classified'; end if;
  if exists (select 1 from pipeline.component_register r join cron.job j on j.jobname = r.name where r.kind = 'job' and r.status = 'retiring' and r.note like '%s2070 classification%') then
    raise exception '(4) a retiring job was classified as paused'; end if;
  raise exception 'CF-DBTEST-PASSED s2070 (hidden settings %, shown settings %)', cardinality(hidden), cardinality(shown);
end $t$;
