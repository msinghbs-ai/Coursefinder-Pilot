do $test$
declare
  receipt constant bigint:=112047;
  existing pipeline.admin_control_events;
  course uuid;
  provider uuid;
  planned uuid;
  actor_id uuid;
  recorded_day date:=(now() at time zone 'Australia/Melbourne')::date;
begin
  select * into strict existing from pipeline.admin_control_events e where e.id=receipt;
  course:=(existing.detail->>'course_id')::uuid;
  provider:=(existing.detail->>'provider_id')::uuid;

  perform security.d74_provider_consumer_measure_v1();
  if not exists(select from pipeline.d74_provider_consumer_daily m
    where m.observed_on=recorded_day and m.provider_id=provider and m.showing_on_both>=2
      and m.admitted_courses=m.showing_on_both+m.admitted_not_served+m.pending_readback) then
    raise exception 'D-8: the actual Canberra Website and Zoho read-back did not reconcile by course';
  end if;
  insert into pipeline.admin_control_events(area,action,target,detail)
  values(existing.area,existing.action,existing.target,existing.detail),
        (existing.area,existing.action,existing.target,existing.detail);
  if (select count(*) from pipeline.d74_downstream_requests q where q.course_id=course and q.plan_id is null)<>4
    or not exists(select from pipeline.d74_downstream_requests q where q.course_id=course
      and q.evidence_id=(existing.detail#>>'{evidence,id}')::uuid and q.domain='description') then
    raise exception 'D-8: the exact receipt did not create four deduplicated course requests';
  end if;
  select coalesce((select c.owner from pipeline.enrich_plan_control c where c.id=1),
    (select p.requested_by from pipeline.enrich_plan_runs p where p.provider_id=provider limit 1)) into actor_id;
  insert into pipeline.enrich_plan_runs(provider_id,mode,steps,requested_by,reason)
  values(provider,'auto','[{"step":"fields","status":"pending"},{"step":"academic_entry","status":"pending"},{"step":"scholarships","status":"pending"}]',
    actor_id,'D-8 fixture') returning id into planned;
  if (select count(*) from pipeline.d74_downstream_requests q where q.course_id=course and q.plan_id=planned)<>4
    or has_function_privilege('authenticated','security.d74_queue_downstream_v1(uuid,uuid,bigint,text)','execute') then
    raise exception 'D-8: the existing planner did not retain the four course-to-plan links or the private route widened';
  end if;
  raise exception 'CF-DBTEST-PASSED s1737 four deduplicated native downstream plan intents and daily stored consumer visibility';
end $test$;
