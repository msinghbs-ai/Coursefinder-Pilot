-- CF-247 s1970 ECB-2 (Platform Admin 16 Dec 2026 23:56, 23:57): the Website and Zoho checks drain the change queue every run; a full reconciliation
-- pass starts only every sync.reconcile_hours or on request; a refresh request starts one at once. Runs on a database with s1970; rolled back.
begin;
create temp table s1970_out(n int, label text, ok boolean, detail text) on commit drop;
do $t$
declare t text; r jsonb; k int := 0;
begin
  -- the scan rows as live holds them (a fresh copy may hold none)
  insert into pipeline.website_sync_scan (entity) select x from unnest(array['reference', 'provider', 'logo', 'rankings', 'scholarship', 'course']) x on conflict do nothing;
  insert into pipeline.zoho_sync_scan (entity) select x from unnest(array['provider', 'campus', 'contact', 'course']) x on conflict do nothing;
  foreach t in array array['website', 'zoho'] loop
    -- a pass finished a minute ago: a run only drains the queue and says when the next pass is due
    execute format('update pipeline.%s_sync_scan set done = true, after_key = null, last_cycle_at = now() - interval ''1 minute''', t);
    execute format('select security.%s_sync_check_v1(50)', t) into r;
    k := k + 1; insert into s1970_out values (k, t || ': pass finished now: drain only, next pass due', r ? 'priority' and r ? 'reconcile_due' and (r->'priority') ? 'rounds', left(r::text, 200));
    -- a refresh request starts a pass at once
    perform security.sync_refresh_request_v1(t, 's1970 test');
    execute format('select security.%s_sync_check_v1(50)', t) into r;
    k := k + 1; insert into s1970_out values (k, t || ': a refresh request starts a pass at once', not r ? 'reconcile_due', left(r::text, 200));
    -- the last pass is older than sync.reconcile_hours: a pass starts
    execute format('update pipeline.%s_sync_scan set done = true, after_key = null, last_cycle_at = now() - make_interval(hours => security.pipeline_num_v1(''sync.reconcile_hours'', 8)::int + 1)', t);
    execute format('select security.%s_sync_check_v1(50)', t) into r;
    k := k + 1; insert into s1970_out values (k, t || ': the last pass older than sync.reconcile_hours: a pass starts', not r ? 'reconcile_due', left(r::text, 200));
  end loop;
  -- the request is checked: a target outside website, zoho and all is refused
  begin perform security.sync_refresh_request_v1('everything', 'x'); k := k + 1; insert into s1970_out values (k, 'an unknown target is refused', false, null);
  exception when others then k := k + 1; insert into s1970_out values (k, 'an unknown target is refused', sqlerrm like 'INVALID_INPUT%', sqlerrm); end;
end $t$;
select n, label, ok, left(detail, 120) detail from s1970_out order by n;
select count(*) filter (where ok) passed, count(*) total from s1970_out;
rollback;
