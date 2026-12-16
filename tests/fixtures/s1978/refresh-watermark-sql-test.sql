-- CF-247 s1978 ECB-2 (Platform Admin 17 Dec 07:32 item 9): a refresh request made while a pass is running is kept and starts the next pass as soon as
-- the running one ends; once that pass has started the request is spent. Website and Zoho once each. Runs on a database with s1970 and s1978; rolled back.
begin;
create temp table s1978_out(n int, label text, ok boolean, detail text) on commit drop;
do $t$
declare t text; r jsonb; k int := 0;
begin
  insert into pipeline.website_sync_scan (entity) select x from unnest(array['reference', 'provider', 'logo', 'rankings', 'scholarship', 'course']) x on conflict do nothing;
  insert into pipeline.zoho_sync_scan (entity) select x from unnest(array['provider', 'campus', 'contact', 'course']) x on conflict do nothing;
  foreach t in array array['website', 'zoho'] loop
    -- a pass started an hour ago and is still running; a refresh is requested now
    insert into pipeline.admin_control_events (area, action, target, detail, created_at) values ('sync', 'pass_started', t, '{}', now() - interval '1 hour');
    perform security.sync_refresh_request_v1(t, 's1978 test');
    -- the running pass ends a minute later than the request (its end is newer than the request)
    execute format('update pipeline.%s_sync_scan set done = true, after_key = null, last_cycle_at = now() + interval ''1 minute''', t);
    execute format('select security.%s_sync_check_v1(50)', t) into r;
    k := k + 1; insert into s1978_out values (k, t || ': a request made during a running pass starts the next pass', not r ? 'reconcile_due'
      and exists (select 1 from pipeline.admin_control_events where area = 'sync' and action = 'pass_started' and target = t and created_at = now()), left(r::text, 160));
    -- that pass ends: the request is spent, the next run only drains and waits
    execute format('update pipeline.%s_sync_scan set done = true, after_key = null, last_cycle_at = now() + interval ''2 minutes''', t);
    execute format('select security.%s_sync_check_v1(50)', t) into r;
    k := k + 1; insert into s1978_out values (k, t || ': once its pass has started the request is spent', r ? 'reconcile_due', left(r::text, 160));
  end loop;
end $t$;
select n, label, ok, left(detail, 120) detail from s1978_out order by n;
select count(*) filter (where ok) passed, count(*) total from s1978_out;
rollback;
