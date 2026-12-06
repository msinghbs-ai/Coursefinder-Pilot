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

do $done$ begin raise exception 'CF-DBTEST-PASSED DEVC stored challenge (exact owned artifact, no network, robots and wrong path refused)'; end $done$;
