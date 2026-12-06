-- D66 rollback only. These cases acknowledge a simulated Firecrawl response. No remote service is called.
do $cases$
declare task jsonb; ack jsonb; old_ticket uuid; n int:=0; item record; receipt jsonb; routed jsonb; replay jsonb; run uuid; answer jsonb; snapshot jsonb;
  signed_identity jsonb; sha text:=repeat('a',64); max_cost numeric; original numeric; cost numeric;
begin
 if security.monitor_checks_per_week_v1('17 16 * * 0') is distinct from 1 or security.monitor_checks_per_week_v1('0,30 12,13 * * *') is distinct from 28
    or security.monitor_checks_per_week_v1('bad') is not null then raise exception 'Weekly check costing'; end if;
 if (select count(*) from pipeline.monitor_routes)<>8 then raise exception 'D66 routes missing'; end if;
 -- Start at zero cap even if existing remote monitors still have URLs. Pauses must retain their IDs.
 select security.monitor_setting_v1('monitor_weekly_credits',150),security.monitor_setting_v1('monitor_credits_per_url',5) into original,cost;
 update pipeline.platform_toolset_settings set value='0' where toolset_key='firecrawl' and key='monitor_weekly_credits';
 loop
  task:=public.svc_monitor_reconcile_claim_v1();
  exit when task->>'done'='true';
  if task->'active' is distinct from 'false'::jsonb or nullif(task->>'monitor_id','') is null then raise exception 'Over-cap remote growth: %',task; end if;
  old_ticket:=(task->>'ticket')::uuid;
  if public.svc_monitor_reconcile_claim_v1()->'busy' is distinct from 'true'::jsonb then raise exception 'Concurrent claims'; end if;
  ack:=public.svc_monitor_reconcile_ack_v1(old_ticket,task->>'monitor_id',null);
  if ack->'ok' is distinct from 'true'::jsonb or public.svc_monitor_reconcile_ack_v1(old_ticket,task->>'monitor_id',null)->'stale' is distinct from 'true'::jsonb then raise exception 'Acknowledgement replay'; end if;
  n:=n+1; if n>(select count(*)+1 from pipeline.monitor_subscriptions) then raise exception 'Pause reconciliation did not converge'; end if;
 end loop;
 if exists(select from pipeline.monitor_subscriptions where active) then raise exception 'Active watch remained over budget'; end if;
 update pipeline.platform_toolset_settings set value=to_jsonb(original) where toolset_key='firecrawl' and key='monitor_weekly_credits';
 n:=0;
 loop
  task:=public.svc_monitor_reconcile_claim_v1(); exit when task->>'done'='true';
  if task->'active' is distinct from 'true'::jsonb or jsonb_array_length(task->'urls')=0 then raise exception 'Expected a budgeted registration'; end if;
  if nullif(task->>'monitor_id','') is null and n=0 then
   old_ticket:=(task->>'ticket')::uuid;
   update pipeline.monitor_subscriptions set request_until=now()-interval '1 second' where request=old_ticket;
   task:=public.svc_monitor_reconcile_claim_v1();
   if task->'recover_create' is distinct from 'true'::jsonb or (task->>'ticket')::uuid=old_ticket then raise exception 'Lost create was not reconciled'; end if;
  end if;
  ack:=public.svc_monitor_reconcile_ack_v1((task->>'ticket')::uuid,coalesce(task->>'monitor_id','fixture-'||(task->>'provider_id')),null);
  if ack->'ok' is distinct from 'true'::jsonb then raise exception 'Failed to record remote registration'; end if;
  n:=n+1; if n>(select count(*)+1 from pipeline.monitor_subscriptions) then raise exception 'Registration did not converge'; end if;
 end loop;
 select coalesce(sum(cardinality(applied_urls)*cost),0) into max_cost from pipeline.monitor_subscriptions where active;
 if max_cost>original or n=0 then raise exception 'Expected live adapter sources within the configured cap'; end if;
 select a.*,s.monitor_id into strict item from pipeline.monitor_adapter_sources a join pipeline.monitor_subscriptions s
  on s.provider_id=a.provider_id and s.target_type='scrape' and s.active and a.url=any(s.applied_urls)
  where a.source_class in ('entry','english','scholarships') order by a.provider_id,a.source_class limit 1;
 signed_identity:=jsonb_build_object('monitor_id',item.monitor_id,'provider_id',item.provider_id,'check_id','D66-rollback',
   'event_type','monitor.page','webhook_id',gen_random_uuid(),'url',item.url,'page_status','changed');
 if not public.svc_monitor_event_v1(signed_identity||jsonb_build_object('provider_id',gen_random_uuid())) ? 'ignored' then raise exception 'Cross-provider monitor accepted'; end if;
 receipt:=public.svc_monitor_event_v1(signed_identity);
 if receipt->'route' is distinct from 'true'::jsonb then raise exception 'Signed changed page not recognised %',receipt; end if;
 if public.svc_monitor_route_v1((receipt->>'id')::bigint,'{}','{}')->>'outcome' is distinct from 'held_no_evidence' then raise exception 'Missing archive accepted'; end if;
 replay:=public.svc_monitor_event_v1(signed_identity);
 if replay->'archive_retry' is distinct from 'true'::jsonb or receipt->'id' is distinct from replay->'id' then raise exception 'Unarchived retry lost'; end if;
 snapshot:=jsonb_build_object('storage_path','aer-artifacts/'||item.provider_id||'/monitor/'||sha||'.json.gz','sha256',sha,'bytes',128);
 routed:=public.svc_monitor_route_v1((receipt->>'id')::bigint,snapshot,'{"action":"untrusted test input"}');
 if routed->>'outcome' is distinct from 'workflow_attached' then raise exception 'Expected evidenced route %',routed; end if;
 select t.run_id into strict run from pipeline.monitor_refresh_runs t where t.event_id=(receipt->>'id')::bigint and t.source_class=item.source_class limit 1;
 if not exists(select from pipeline.university_runs r where r.id=run and r.template_key='university.standard' and r.trigger='changed_pages') then raise exception 'Wrong workflow'; end if;
 if public.svc_monitor_event_v1(signed_identity)->'duplicate' is distinct from 'true'::jsonb then raise exception 'Archived event was replayed'; end if;
 perform public.svc_monitor_route_v1((receipt->>'id')::bigint,snapshot,'{}');
 if (select count(*) from pipeline.monitor_refresh_runs where event_id=(receipt->>'id')::bigint)<>jsonb_array_length(routed->'runs') then raise exception 'Duplicate workflow created'; end if;
 answer:=security.workflow_advance_v1(run);
 if answer#>>'{answer,status}' is distinct from 'done' or answer#>>'{answer,n_out}'<>'1' then raise exception 'Dispatcher escaped its single-page plan %',answer; end if;
 if security.workflow_stage_v1(run,'admit','{}')->>'status' is distinct from 'held' then raise exception 'Undeployed module writer was allowed to admit'; end if;
end $cases$;

do $contracts$
declare work pipeline.monitor_refresh_runs; owner uuid; reg pipeline.fee_schedule_registrations; wrong uuid:=gen_random_uuid();
 answer jsonb; alleged jsonb; paused jsonb; req bigint; prior int; f pipeline.provider_fact_sources;
begin
 select * into strict work from pipeline.monitor_refresh_runs order by run_id limit 1;
 select x.* into strict reg from pipeline.fee_schedule_registrations x join catalogue.providers p on security.zoho_v2_provider_cricos_v1(p.id)=x.provider_cricos
   where x.state='active' and not x.capture_only and security.provider_page_host_v1(p.id,x.url)='own' limit 1;
 select p.id into strict owner from catalogue.providers p where security.zoho_v2_provider_cricos_v1(p.id)=reg.provider_cricos limit 1;
 work.registration:=reg.schedule_key; work.fee_year:=reg.fee_year; work.url:=reg.url;
 answer:=security.monitor_fee_stage_v1(work,wrong,'read');
 if answer->>'status' is distinct from 'held' then raise exception 'Foreign fee registration accepted'; end if;
 if security.monitor_fee_stage_v1(work,owner,'admit')->>'status' is distinct from 'held' then raise exception 'Apply without preview'; end if;
 answer:=security.monitor_fee_stage_v1(work,owner,'read');
 if answer->>'status' is distinct from 'wait' then raise exception 'No fee preview: %',answer; end if;
 select fee_request into strict req from pipeline.monitor_refresh_runs where run_id=work.run_id;
 if not exists(select from pipeline.edge_invocations where request_id=req and function_name='fee-schedule-etl' and body->>'mode'='dry_run'
  and body->>'schedule'=reg.schedule_key) then raise exception 'Wrong fee preview dispatch'; end if;
 -- The asynchronous request only leaves the database after commit. Here its response is synthetic.
 work.fee_request:=req; work.fee_mode:='dry_run';
 alleged:=jsonb_build_object('ok',true,'mode','dry_run','schedule',reg.schedule_key,'held',false,'parsedRows',20,'rejectedRows',0,'sha256',repeat('3',64),'preview','{}'::jsonb);
 insert into net._http_response(id,status_code,content) values(req,200,alleged::text);
 answer:=security.monitor_fee_stage_v1(work,owner,'read');
 if answer->>'status' is distinct from 'done' then raise exception 'Matching fee preview did not pass %',answer; end if;
 select preview_sha into work.preview_sha from pipeline.monitor_refresh_runs where run_id=work.run_id;
 answer:=security.monitor_fee_stage_v1(work,owner,'admit');
 if answer->>'status' is distinct from 'wait' or not exists(select from pipeline.monitor_refresh_runs t join pipeline.edge_invocations e on e.request_id=t.fee_request
    where t.run_id=work.run_id and e.body->>'mode'='apply' and e.body->>'expected_sha256'=repeat('3',64)) then raise exception 'Apply did not bind preview bytes'; end if;
 select * into strict f from pipeline.provider_fact_sources where kind='intake_calendar' and decision is null and decided_by is null limit 1;
 work.url:=f.url; work.registration:=f.id::text;
 answer:=security.monitor_calendar_stage_v1(work,wrong,'fetch');
 if answer->>'status' is distinct from 'held' then raise exception 'Foreign calendar registration accepted'; end if;
 -- A manual pause survives the scheduled planner until the operator explicitly reopens registration.
 paused:=public.svc_monitor_control_v1(true);
 if not paused ? 'monitor_ids' or exists(select from pipeline.monitor_desired_pages where within_budget) then raise exception 'Manual pause lost'; end if;
 perform security.monitor_watchlist_plan_v1();
 if exists(select from pipeline.monitor_watchlist where status='planned') then raise exception 'Scheduled reconciliation cancelled the pause'; end if;
 perform public.svc_monitor_control_v1(false);
 if not exists(select from pipeline.monitor_desired_pages where within_budget) then raise exception 'Manual registration did not resume'; end if;
end $contracts$;
