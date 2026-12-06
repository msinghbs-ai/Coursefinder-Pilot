-- CF-247 s1715, COORD-294. Verify remote registrations and retain vendor delivery failures for retry.
-- Replaces: security.monitor_refresh_tick_v1().
-- Retires: nothing.
do $pre$ begin
 if md5(pg_get_functiondef('security.monitor_refresh_tick_v1()'::regprocedure)) is distinct from '01db4ca85870e59cdcd18f2c59f800e4'
 then raise exception 's1715 monitor reconciliation predecessor changed'; end if;
end $pre$;

create table pipeline.monitor_remote_inventory (
 monitor_id text primary key,provider_id uuid not null references catalogue.providers(id),ticket uuid,due_at timestamptz not null default now(),
 requested_at timestamptz,checked_at timestamptz,registered_at timestamptz not null,state text not null default 'pending'
 check(state in ('pending','verified','drift','unknown')),expected_urls integer not null, result jsonb
);
comment on table pipeline.monitor_remote_inventory is 'Records the latest read-only vendor registration check for each monitor, including its lease, target count, configuration drift and next check.';
alter table pipeline.monitor_remote_inventory enable row level security;
revoke all on pipeline.monitor_remote_inventory from public,anon,authenticated,service_role;
insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values('firecrawl','monitor_inventory_hours','Monitor inventory interval','Read the remote subscription without running a crawl and compare the active targets, schedule and callback.',
 'number','24',1,168,'hours',9108,'Firecrawl Monitor','security.monitor_inventory_tick_v1','COORD-294'),
 ('firecrawl','monitor_inventory_batch','Remote monitors per check','Maximum number of read-only remote registrations checked at each existing monitor tick.',
 'number','4',1,10,'monitors',9109,'Firecrawl Monitor','security.monitor_inventory_tick_v1','COORD-294');

create function security.monitor_inventory_tick_v1() returns integer language plpgsql security definer set search_path='' as $fn$
declare ticket_id uuid:=gen_random_uuid(); batch jsonb; deadline timestamptz:=now()+make_interval(mins=>greatest(1,security.pipeline_num_v1('workflow.lease_minutes',10)::int));
begin
 insert into pipeline.monitor_remote_inventory(monitor_id,provider_id,registered_at,expected_urls)
 select s.monitor_id,s.provider_id,s.changed_at,cardinality(s.applied_urls) from pipeline.monitor_subscriptions s where s.active and s.monitor_id is not null
 on conflict(monitor_id) do update set registered_at=excluded.registered_at,expected_urls=excluded.expected_urls,state='pending',ticket=null,due_at=now(),
  result=null,checked_at=null where monitor_remote_inventory.registered_at is distinct from excluded.registered_at;
 with picked as materialized (
   select i.monitor_id,s.applied_urls,s.applied_settings->>'cron' cron from pipeline.monitor_remote_inventory i
   join pipeline.monitor_subscriptions s on s.monitor_id=i.monitor_id and s.provider_id=i.provider_id and s.active
   where i.due_at<=now() order by i.due_at,i.monitor_id limit greatest(1,security.monitor_setting_v1('monitor_inventory_batch',4)::int) for update of i skip locked
 ), leased as (
   update pipeline.monitor_remote_inventory i set ticket=ticket_id,due_at=deadline,requested_at=now() from picked p where i.monitor_id=p.monitor_id
   returning p.monitor_id id,p.applied_urls urls,p.cron
 ) select jsonb_agg(to_jsonb(l)) into batch from leased l;
 if batch is null then return 0; end if;
 perform pipeline.svc_pilot_submit_nonce('firecrawl-monitor-webhook',jsonb_build_object('action','audit','ticket',ticket_id,'monitors',batch));
 return jsonb_array_length(batch);
end $fn$;
revoke all on function security.monitor_inventory_tick_v1() from public,anon,authenticated,service_role;

create function public.svc_monitor_inventory_record_v1(p_id text,p_ticket uuid,p_result jsonb) returns boolean
language plpgsql security definer set search_path='' as $fn$
declare row_now pipeline.monitor_remote_inventory; state_now text:=p_result->>'state';
begin
 select i.* into row_now from pipeline.monitor_remote_inventory i join pipeline.monitor_subscriptions s on s.monitor_id=i.monitor_id
  and s.provider_id=i.provider_id and s.active and s.changed_at=i.registered_at
 where i.monitor_id=p_id and i.ticket=p_ticket for update of i;
 if not found then return false; end if;
 if state_now is null or state_now not in ('verified','unknown','drift') then return false; end if;
 if state_now='verified' and (p_result->'active' is distinct from 'true'::jsonb or p_result->'expected' is distinct from to_jsonb(row_now.expected_urls)
  or p_result->'remote' is distinct from to_jsonb(row_now.expected_urls) or p_result->'matched' is distinct from to_jsonb(row_now.expected_urls)) then return false; end if;
 update pipeline.monitor_remote_inventory set ticket=null,checked_at=now(),state=state_now,result=p_result,
   due_at=now()+make_interval(hours=>greatest(1,security.monitor_setting_v1('monitor_inventory_hours',24)::int)) where monitor_id=p_id;
 if state_now='drift' and row_now.state is distinct from 'drift' then
   perform security.flag_raise_v1('job',p_id,row_now.provider_id,'monitor','monitor_registration_drift','Verified Firecrawl settings differ from the registered target set',
     'hard','monitor-refresh','auto',p_result,null,null);
 end if;
 return true;
end $fn$;
revoke all on function public.svc_monitor_inventory_record_v1(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.svc_monitor_inventory_record_v1(text,uuid,jsonb) to service_role;

do $wire$ declare d text:=pg_get_functiondef('security.monitor_refresh_tick_v1()'::regprocedure); anchor text:=' return jsonb_build_object(''plan'',plan,''dead_man_flags'',n,''registration_request'',request_id);';
begin
 if strpos(d,anchor)=0 then raise exception 's1715 monitor tick anchor changed'; end if;
 execute replace(d,anchor,' perform security.monitor_inventory_tick_v1();'||chr(10)||anchor);
end $wire$;
insert into pipeline.release_records(release,migration_version,functions)
select 's1715','20261213142000',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure))) from unnest(array[
 'security.monitor_refresh_tick_v1()','security.monitor_inventory_tick_v1()','public.svc_monitor_inventory_record_v1(text,uuid,jsonb)']) f;
