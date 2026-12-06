-- The request queue and these audit callbacks roll back with the migration.
do $case$ declare n int; x pipeline.monitor_remote_inventory; proof jsonb;
begin
 n:=security.monitor_inventory_tick_v1();
 if n not between 1 and security.monitor_setting_v1('monitor_inventory_batch',4)::int then raise exception 'Unexpected audit batch %',n; end if;
 select * into strict x from pipeline.monitor_remote_inventory where ticket is not null order by monitor_id limit 1;
 proof:=jsonb_build_object('state','verified','expected',x.expected_urls,'matched',x.expected_urls,'remote',x.expected_urls,'active',true);
 if public.svc_monitor_inventory_record_v1(x.monitor_id,gen_random_uuid(),proof) or
    public.svc_monitor_inventory_record_v1(x.monitor_id,x.ticket,proof||'{"matched":-1}'::jsonb) then raise exception 'Invalid inventory receipt accepted'; end if;
 if not public.svc_monitor_inventory_record_v1(x.monitor_id,x.ticket,proof) or public.svc_monitor_inventory_record_v1(x.monitor_id,x.ticket,proof) then
   raise exception 'Audit proof not consumed exactly once'; end if;
 if not exists(select from pipeline.monitor_remote_inventory where monitor_id=x.monitor_id and state='verified' and checked_at is not null and due_at>now())
 then raise exception 'Missing durable remote read-back'; end if;
end $case$;
