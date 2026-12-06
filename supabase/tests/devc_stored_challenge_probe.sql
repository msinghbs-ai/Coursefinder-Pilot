-- D68. Rehearse the stored-artifact step for an exact typed challenge receipt.
create function security.brain_challenge_stored_input_v1(p_gap bigint) returns jsonb
language sql stable security definer set search_path='' as $fn$
  with candidates as (
    select distinct c.id course_id,e.id evidence_id,e.content_hash sha256
    from pipeline.gap_register g join pipeline.ondemand_crawls crawl
      on crawl.id=case when pg_input_is_valid(g.evidence->>'crawl_id','uuid') then (g.evidence->>'crawl_id')::uuid end
      and crawl.provider_id=g.provider_id and g.source_key='crawl:'||crawl.id
    join pipeline.coverage_course_pages binding on binding.provider_id=g.provider_id and binding.url=crawl.page_url
      and binding.status='bound' and binding.read_status='read'
    join catalogue.courses c on c.id=binding.course_id and c.provider_id=binding.provider_id and c.lifecycle_status='active'
    join pipeline.evidence_artifacts e on e.id=binding.evidence_id and e.source_url=crawl.page_url
      and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' and (e.valid_to is null or e.valid_to>now())
      and pipeline.evidence_provider_v1(e.entity_id,e.metadata,e.id)=g.provider_id
    where g.id=p_gap and g.scope_kind='university' and g.scope_key=g.provider_id::text and g.module='crawl'
      and g.gap_kind='d68_roadblock' and g.opened_by='brain-detector' and g.evidence->>'class_key'='challenge_page'
      and security.brain_crawl_class_v1(crawl.state,crawl.refused)='challenge_page'
  )
  select case when count(*)=1 then jsonb_agg(to_jsonb(candidates))->0 end from candidates
$fn$;
revoke all on function security.brain_challenge_stored_input_v1(bigint) from public,anon,authenticated,service_role;

do $patch$
declare
  body text:=pg_get_functiondef('security.brain_stored_read_v1(bigint)'::regprocedure);
  anchor text:=$old$    from pipeline.gap_register g$old$;
begin
  if md5(body)<>'f7786a553354bd4dbf663ff99027cfa2' or (length(body)-length(replace(body,anchor,'')))/length(anchor)<>1 then
    raise exception 'DEVC: the stored-read baseline changed'; end if;
  body:=replace(body,'g.evidence->>','input.proof->>');
  execute replace(body,anchor,anchor||$new$
    cross join lateral (select case when g.gap_kind='d68_roadblock' and g.evidence->>'class_key'='challenge_page'
      then security.brain_challenge_stored_input_v1(g.id) else g.evidence end proof) input$new$);
end $patch$;
-- Only the stored proof step has a verified path. The alternate source and structured routes stay gated.
update pipeline.brain_playbooks set active=true where class_key='challenge_page' and version=1;
update pipeline.brain_playbook_steps set enabled=true where class_key='challenge_page' and version=1 and position=1 and action_kind='stored_read';

do $proof$
declare
  example record;
  capture uuid:=gen_random_uuid();
  job uuid:=gen_random_uuid();
  challenge_gap bigint;
  fixture_flag bigint;
  fixture_key text:='devc-challenge-'||gen_random_uuid();
  proof jsonb;
begin
  select cp.course_id, cp.provider_id, cp.url,e.id evidence_id,e.content_hash into strict example
  from pipeline.coverage_course_pages cp join catalogue.courses c on (c.id,c.provider_id)=(cp.course_id,cp.provider_id)
  join pipeline.evidence_artifacts e on e.id=cp.evidence_id and e.entity_id=c.id and e.source_url=cp.url
  where cp.status='bound' and cp.read_status='read' and c.lifecycle_status='active'
    and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' and (e.valid_to is null or e.valid_to>now())
    and security.provider_page_host_v1(cp.provider_id,cp.url)='own'
    and not exists(select from pipeline.coverage_course_pages duplicate where duplicate.url=cp.url
      and duplicate.provider_id=cp.provider_id and duplicate.status='bound' and duplicate.course_id<>cp.course_id)
  order by cp.course_id limit 1;
  insert into pipeline.reader_jobs(id,route,reader_version,slot,items_total,state,requested_by,reason)
    values(job,'page_text_v1',fixture_key,'reader-01',1,'done',fixture_key,fixture_key);
  insert into pipeline.reader_job_results(evidence_id,route,reader_version,job_id,status,output,evidence_sha256)
    values(example.evidence_id,'page_text_v1',fixture_key,job,'ok','{"text":"Synthetic stored course text"}',example.content_hash);
  insert into pipeline.ondemand_crawls(id,provider_id,mapping_version,reservation_key,include_paths,page_limit,state,refused,
    reason,requested_via,finished_at,page_url)
  values(capture,example.provider_id,1,fixture_key,'{}',1,'failed','DIRECT_CHALLENGE:marker:captcha',
    fixture_key,'probe',now(),example.url);
  challenge_gap:=security.engine_gap_open_v1('d68_roadblock','university',example.provider_id::text,example.provider_id,'crawl',
    jsonb_build_object('class_key','challenge_page','crawl_id',capture),'brain-detector','crawl:'||capture);
  proof:=security.brain_stored_read_v1(challenge_gap);
  if proof->>'status' is distinct from 'verified' or proof->>'reader_job_id' is distinct from job::text
    or proof ? 'text' or proof ? 'url' then raise exception 'DEVC: exact stored proof was unavailable or exposed data: %',proof; end if;
  update pipeline.ondemand_crawls set refused='ROBOTS_DISALLOWED' where id=capture;
  if security.brain_stored_read_v1(challenge_gap)->>'status' is distinct from 'no_verified_stored_read' then
    raise exception 'DEVC: a robots refusal was treated as a challenge'; end if;
  update pipeline.ondemand_crawls set refused='DIRECT_CHALLENGE:marker:captcha',page_url=example.url||'?other-path=1' where id=capture;
  if security.brain_stored_read_v1(challenge_gap)->>'status' is distinct from 'no_verified_stored_read' then
    raise exception 'DEVC: a different page was treated as the exact owned binding'; end if;
  update pipeline.ondemand_crawls set page_url=example.url where id=capture;

  insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind)
    values('ondemand_crawl',capture::text,example.provider_id,'crawl','challenge_page','Fixture','brain-detector','soft') returning id into fixture_flag;
  insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version,next_at)
    values(challenge_gap,fixture_flag,'challenge_page',1,'-infinity');
  perform security.brain_governed_work_v1(1);
  if not exists(select from pipeline.brain_gap_progress where gap_id=challenge_gap and state='solved')
    or not exists(select from pipeline.recovery_actions a where a.rule_key='brain_stall_observe' and a.scope_key=challenge_gap::text
      and a.action='stored_read' and a.result->>'outcome'='solved' and a.result->'actual_usd'='0'::jsonb) then
    raise exception 'DEVC: the actual scheduled action did not record the zero-cost stored proof'; end if;
end $proof$;

-- Read the exact on-demand reservation and reuse the allowance's accounting day and cap.
create function security.brain_budget_window_read_v1(p_gap bigint) returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare
  refused pipeline.spend_reservations;
  request pipeline.on_demand_requests;
  daily_cap numeric:=security.fc_setting_num_v1('ondemand_credits_per_day',4000);
  platform_day date:=(now() at time zone 'Australia/Melbourne')::date;
  next_window timestamptz:=((platform_day+1)::timestamp at time zone 'Australia/Melbourne');
  used_today numeric;
  used_request numeric;
  receipt jsonb;
begin
  select r.* into refused from pipeline.gap_register g join pipeline.ondemand_crawls c
    on c.id::text=g.evidence->>'crawl_id' and c.provider_id=g.provider_id and g.source_key='crawl:'||c.id
  join pipeline.spend_reservations r on r.logical_key='ondemand-crawl:'||c.id
    and r.provider_id=c.provider_id and r.state='refused' and r.refusal='ondemand_allowance'
  where g.id=p_gap and g.gap_kind='d68_roadblock' and g.scope_kind='university' and g.scope_key=g.provider_id::text
    and g.module='crawl' and g.opened_by='brain-detector' and g.evidence->>'class_key'='spend_cap_reached'
    and security.brain_crawl_class_v1(c.state,c.refused)='spend_cap_reached';
  if not found then return jsonb_build_object('status','failed','reason','NO_EXACT_ALLOWANCE_REFUSAL'); end if;
  select * into request from pipeline.on_demand_requests q where q.id=refused.on_demand_request
    and q.state='open' and q.expires_at>now();
  if not found then return jsonb_build_object('status','failed','reason','ON_DEMAND_REQUEST_CLOSED'); end if;
  select coalesce(sum(coalesce(r.units_actual,r.units_reserved)) filter(where r.day=platform_day),0),
    coalesce(sum(coalesce(r.units_actual,r.units_reserved)) filter(where r.on_demand_request=request.id),0)
    into used_today,used_request from pipeline.spend_reservations r
    where r.on_demand_request is not null and r.state in ('reserved','uncertain','settled')
      and (r.day=platform_day or r.on_demand_request=request.id);
  receipt:=jsonb_build_object('request',request.id,'cap_credits',daily_cap,'used_credits',used_today,
    'attempt_credits',refused.units_reserved,'day',platform_day);
  if used_request+refused.units_reserved>nullif(request.estimate->>'credit_cap','')::numeric then
    return receipt||jsonb_build_object('status','failed','reason','ON_DEMAND_REQUEST_CAP');
  end if;
  if used_today+refused.units_reserved<=daily_cap then
    return receipt||jsonb_build_object('status','solved','reason','ON_DEMAND_ALLOWANCE_AVAILABLE');
  end if;
  if refused.units_reserved>daily_cap or request.expires_at<=next_window then
    return receipt||jsonb_build_object('status','failed','reason','NO_WINDOW_WITHIN_REQUEST_SCOPE');
  end if;
  return receipt||jsonb_build_object('status','defer_budget_window','next_at',next_window,'reason','ON_DEMAND_ALLOWANCE_FULL');
end $fn$;
revoke all on function security.brain_budget_window_read_v1(bigint) from public,anon,authenticated,service_role;

do $budget_route$
declare
  d text:=pg_get_functiondef('security.brain_governed_work_v1(integer)'::regprocedure);
  choose text:=$old$          ('observe_plan_gate','d63_qualified_adoption_receipt'),('stored_read','owned_course_artifact_read'),$old$;
  run_action text:=$old$    elsif item.action_kind='stored_read' then$old$;
  wait_outcome text:=$old$      when 'advance' then 'advance'$old$;
  next_retry text:=$old$      next_at=case when outcome='advance' then now() else now()+make_interval(mins=>retry_minutes) end,$old$;
begin
  if md5(d)<>'992dd04d031cc8f4456b3a41e4724e57' then raise exception 'DEVC: budget observation baseline changed'; end if;
  d:=replace(d,choose,choose||$new$
          ('budget_window_read','next_budget_window_available'),$new$);
  d:=replace(d,run_action,$new$    elsif item.action_kind='budget_window_read' then
      observation:=security.brain_budget_window_read_v1(item.gap_id);
$new$||run_action);
  d:=replace(d,wait_outcome,wait_outcome||$new$
      when 'defer_budget_window' then case when step_attempt<=item.max_attempts then 'wait' else 'exception' end$new$);
  execute replace(d,next_retry,$new$      next_at=case when outcome='advance' then now()
        when outcome='wait' and observation->>'status'='defer_budget_window' then (observation->>'next_at')::timestamptz
        else now()+make_interval(mins=>retry_minutes) end,$new$);
end $budget_route$;

update pipeline.brain_action_routes set target='security.brain_budget_window_read_v1(bigint)'::regprocedure,execution_mode='observation'
where action_kind='budget_window_read' and toolset_key='pipeline';

do $budget_proof$
declare
  sample record;
  gap bigint;
  flag bigint;
  previous_reservations bigint;
  proof jsonb;
  next_window timestamptz:=(((now() at time zone 'Australia/Melbourne')::date+1)::timestamp at time zone 'Australia/Melbourne');
begin
  select c.id,c.provider_id,r.on_demand_request,r.units_reserved into strict sample
  from pipeline.ondemand_crawls c join pipeline.spend_reservations r on r.logical_key='ondemand-crawl:'||c.id
  where c.id='eb0739c9-6e69-4ae1-abdf-f81728ebe7a1' and r.refusal='ondemand_allowance';
  gap:=security.engine_gap_open_v1('d68_roadblock','university',sample.provider_id::text,sample.provider_id,'crawl',
    jsonb_build_object('class_key','spend_cap_reached','crawl_id',sample.id),'brain-detector','crawl:'||sample.id);
  if security.brain_budget_window_read_v1(gap)->>'reason' is distinct from 'ON_DEMAND_REQUEST_CLOSED' then
    raise exception 'DEVC: a closed on-demand request was treated as eligible for a fresh window'; end if;
  select count(*) into previous_reservations from pipeline.spend_reservations;
  update pipeline.on_demand_requests set state='open',expires_at=next_window+interval '1 hour',
    estimate=estimate-'credit_cap' where id=sample.on_demand_request;
  update pipeline.platform_toolset_settings set value=to_jsonb(sample.units_reserved)
    where toolset_key='firecrawl' and key='ondemand_credits_per_day';
  proof:=security.brain_budget_window_read_v1(gap);
  if proof->>'status' is distinct from 'defer_budget_window' or (proof->>'next_at')::timestamptz is distinct from next_window then
    raise exception 'DEVC: the exact refusal did not defer past the daily cap: %',proof; end if;
  update pipeline.brain_playbook_steps set enabled=true where class_key='spend_cap_reached' and action_kind='budget_window_read';
  insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind)
  values('ondemand_crawl',sample.id::text,sample.provider_id,'crawl','spend_cap_reached','Fixture','brain-detector','soft')
  returning id into flag;
  insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version,next_at)
  values(gap,flag,'spend_cap_reached',1,'-infinity');
  perform security.brain_governed_work_v1(1);
  if not exists(select from pipeline.brain_gap_progress a where a.gap_id=gap and a.state='queued' and a.next_at=next_window)
    or (select count(*) from pipeline.spend_reservations)<>previous_reservations then
    raise exception 'DEVC: the scheduled budget observation failed to defer safely without reserving spend'; end if;
end $budget_proof$;

do $done$ begin raise exception 'CF-DBTEST-PASSED DEVC stored challenge and allowance-window observations'; end $done$;
