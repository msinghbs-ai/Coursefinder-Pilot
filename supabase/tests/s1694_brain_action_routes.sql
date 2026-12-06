-- Rolled-back fixture. Synthetic artifact and reader receipts stay inside the fixture transaction.
do $test$
declare
  example record;
  v_evidence uuid:=gen_random_uuid();
  v_job uuid:=gen_random_uuid();
  v_key text:='s1694-fixture-'||gen_random_uuid();
  v_hash text:=encode(sha256(convert_to(v_key,'UTF8')),'hex');
  v_gap bigint;
  result jsonb;
  proof jsonb;
begin
  select c.id,c.provider_id,allowed.host into strict example
  from catalogue.courses c
  cross join lateral unnest(security.provider_hosts_v1(c.provider_id)) as allowed(host)
  where c.lifecycle_status='active' and allowed.host ~ '^[a-z0-9.-]+$'
    and not exists(select from pipeline.coverage_course_pages p where p.course_id=c.id)
  limit 1;

  insert into pipeline.evidence_artifacts(id,entity_id,evidence_type,source_url,storage_path,content_hash,mime_type)
  values (v_evidence,example.id,'source_snapshot','https://'||example.host||'/'||v_key,'fixture/'||v_key,v_hash,'text/html');
  insert into pipeline.coverage_course_pages(course_id,provider_id,status,read_status,url,evidence_id)
  values (example.id,example.provider_id,'bound','read','https://'||example.host||'/'||v_key,v_evidence);
  insert into pipeline.reader_jobs(id,route,reader_version,slot,items_total,state,requested_by,reason)
  values (v_job,'page_text_v1',v_key,'reader-01',1,'done',v_key,v_key);
  insert into pipeline.reader_job_results(evidence_id,route,reader_version,job_id,status,output,evidence_sha256)
  values (v_evidence,'page_text_v1',v_key,v_job,'ok','{"text":"Synthetic fixture text"}',v_hash);
  v_gap:=security.engine_gap_open_v1('canary_drift','university',example.provider_id::text,example.provider_id,'fees',
    jsonb_build_object('evidence_id',v_evidence,'sha256',v_hash,'course_id',example.id),'s1694-fixture',v_key);
  result:=security.brain_stored_read_v1(v_gap);
  if result->>'status' is distinct from 'verified' or result->>'reader_job_id' is distinct from v_job::text or result ? 'text' then
    select jsonb_build_object('scope',g.provider_id=cp.provider_id,'binding',cp.status,'read',cp.read_status,
      'owner',pipeline.evidence_provider_v1(e.entity_id,e.metadata,e.id)=g.provider_id,
      'hash',e.content_hash=g.evidence->>'sha256','course',cp.course_id::text=g.evidence->>'course_id',
      'host',lower(substring(e.source_url from '(?i)^https?://([a-z0-9.-]+)(?:/|[?#]|$)')),
      'allowed',security.provider_hosts_v1(g.provider_id),'valid',e.valid_to is null or e.valid_to>now(),
      'text',exists(select from pipeline.reader_job_results j where j.job_id=v_job and j.evidence_sha256=e.content_hash and j.status='ok'))
    into proof
    from pipeline.gap_register g join pipeline.evidence_artifacts e on e.id=v_evidence
    join pipeline.coverage_course_pages cp on cp.course_id=example.id where g.id=v_gap;
    raise exception 's1694: valid proof missing or leaked content: %, predicates %',result,proof;
  end if;

  update pipeline.gap_register set evidence=jsonb_set(evidence,'{sha256}',to_jsonb(repeat('9',64))) where id=v_gap;
  if security.brain_stored_read_v1(v_gap)->>'status' is distinct from 'no_verified_stored_read'
    then raise exception 's1694: mismatched hash was accepted'; end if;
  update pipeline.gap_register set evidence=jsonb_set(evidence,'{sha256}',to_jsonb(v_hash)) where id=v_gap;

  update pipeline.evidence_artifacts set source_url='https://'||example.host||':443@wrong.invalid/'||v_key where id=v_evidence;
  if security.brain_stored_read_v1(v_gap)->>'status' is distinct from 'no_verified_stored_read'
    then raise exception 's1694: foreign URL passed the ownership check'; end if;

  if (select count(*) from pipeline.brain_action_routes) < 11
    or not exists (select from pipeline.brain_action_routes where action_kind='http_read' and execution_mode='pending_gate' and target is null)
    or has_function_privilege('authenticated','security.brain_stored_read_v1(bigint)','execute')
    then raise exception 's1694: action routes are incomplete or caller grants are too broad'; end if;
end $test$;
do $done$ begin raise exception 'CF-DBTEST-PASSED s1694 (route registry and exact stored-read proof)'; end $done$;
