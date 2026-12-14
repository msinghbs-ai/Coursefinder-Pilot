CREATE OR REPLACE FUNCTION security.d74_provider_consumer_measure_v1()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare measured integer;
begin
  with receipts as materialized (
    select distinct on (e.detail->>'table',e.detail->>'row_id') e.id,e.detail payload,
      (e.detail->>'provider_id')::uuid provider_id,(e.detail->>'course_id')::uuid course_id
    from pipeline.admin_control_events e where e.action='pilot_write_v1' and e.detail->>'by'='D74'
      and e.detail->>'method' in ('row_verified','schedule_verified')
      and pg_input_is_valid(e.detail->>'provider_id','uuid') and pg_input_is_valid(e.detail->>'course_id','uuid')
    order by e.detail->>'table',e.detail->>'row_id',e.id desc
  ), per_course as (
    select r.provider_id,r.course_id,
      bool_and(coalesce(o.state='valid' and o.consumer->>'website'='showing' and o.consumer->>'zoho'='showing',false)) showing,
      bool_or(o.state is null or o.consumer->>'website' is null or o.consumer->>'zoho' is null) pending
    from receipts r join catalogue.courses c on c.id=r.course_id and c.provider_id=r.provider_id and c.lifecycle_status='active'
    left join lateral(select v.state,v.consumer from pipeline.pilot_write_outcomes v
      where v.receipt_event_id=r.id order by v.id desc limit 1) o on true
    where security.d74_receipt_payload_active_v1(r.payload,r.course_id)
    group by 1,2
  )
  insert into pipeline.d74_provider_consumer_daily(observed_on,provider_id,admitted_courses,showing_on_both,
    admitted_not_served,pending_readback,provider_published)
  select (now() at time zone 'Australia/Melbourne')::date,c.provider_id,count(*),
    count(*) filter(where c.showing),count(*) filter(where not c.showing and not c.pending),
    count(*) filter(where not c.showing and c.pending),
    not exists(select from security.provider_hidden_v1 h where h.provider_id=c.provider_id)
  from per_course c group by c.provider_id
  on conflict(observed_on,provider_id) do update
  set admitted_courses=excluded.admitted_courses,showing_on_both=excluded.showing_on_both,
    admitted_not_served=excluded.admitted_not_served,pending_readback=excluded.pending_readback,
    provider_published=excluded.provider_published,observed_at=now();
  get diagnostics measured=row_count;
  return measured;
end $function$
