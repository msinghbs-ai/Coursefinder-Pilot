CREATE OR REPLACE FUNCTION security.d74_course_monitor_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  item record;
  new_ticket uuid:=gen_random_uuid();
  work jsonb:='[]';
  total integer:=0;
  held integer:=0;
  bytes integer:=security.pipeline_num_v1('d74.monitor_document_bytes',3145728)::integer;
  due_before timestamptz:=now()-make_interval(hours=>security.pipeline_num_v1('d74.monitor_cadence_hours',72)::integer);
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-course-monitor')) then return jsonb_build_object('busy',true); end if;
  with scopes as materialized (select * from security.d74_course_monitor_scopes_v1()),
  registered as (
    insert into pipeline.d74_course_monitors(link_id,source_url)
    select s.link_id,s.source_url from scopes s
    on conflict(link_id) do update set source_url=excluded.source_url,active=true,
      fingerprint=null,checked_at=null,last_status=null,last_reason=null,ticket=null,lease_until=null
    where pipeline.d74_course_monitors.source_url is distinct from excluded.source_url or not pipeline.d74_course_monitors.active
    returning link_id
  )
  update pipeline.d74_course_monitors w set active=false,ticket=null,lease_until=null
    where w.active and not exists(select from scopes s where s.link_id=w.link_id);

  for item in
    select w.link_id,w.source_url,w.fingerprint,s.course_id,s.provider_id,
      security.provider_hosts_v1(s.provider_id) hosts,
      security.provider_page_host_v1(s.provider_id,w.source_url) ownership
    from pipeline.d74_course_monitors w join security.d74_course_monitor_scopes_v1() s on s.link_id=w.link_id
    where w.active and w.source_url=s.source_url and (w.checked_at is null or w.checked_at<=due_before)
      and (w.lease_until is null or w.lease_until<=now())
    order by w.checked_at nulls first,w.link_id
    limit security.pipeline_num_v1('d74.monitor_pages_per_tick',64)::integer
    for update of w skip locked
  loop
    if item.source_url !~ '^https://[^/?#@[:space:]]+([/?][^#[:space:]]*)?$'
      or item.ownership is distinct from 'own' or cardinality(item.hosts)=0 then
      update pipeline.d74_course_monitors set checked_at=now(),last_status='held',
        last_reason='ACTIVE_HTTPS_PROVIDER_HOST_UNPROVED',ticket=null,lease_until=null where link_id=item.link_id;
      held:=held+1;
      continue;
    end if;
    update pipeline.d74_course_monitors set ticket=new_ticket,lease_until=now()+interval '10 minutes' where link_id=item.link_id;
    work:=work||jsonb_build_array(jsonb_build_object('link_id',item.link_id,'url',item.source_url,
      'fingerprint',item.fingerprint,'course_id',item.course_id,'provider_id',item.provider_id,'hosts',to_jsonb(item.hosts)));
    total:=total+1;
    -- Fixed Edge fan-out bound: one direct task per item in a small worker invocation.
    if jsonb_array_length(work)=8 then
      perform pipeline.svc_pilot_submit_nonce('ondemand-crawl',jsonb_build_object('action','course_monitor','mode','course_monitor',
        'ticket',new_ticket,'document_bytes',bytes,'items',work));
      work:='[]';
    end if;
  end loop;
  if jsonb_array_length(work)>0 then
    perform pipeline.svc_pilot_submit_nonce('ondemand-crawl',jsonb_build_object('action','course_monitor','mode','course_monitor',
      'ticket',new_ticket,'document_bytes',bytes,'items',work));
  end if;
  return jsonb_build_object('dispatched',total,'held_before_request',held);
end $function$
