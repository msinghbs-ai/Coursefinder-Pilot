do $proof$
declare
  sydney uuid:='68022bdf-43e8-44b3-ac14-e9eed9f71e83';
  earlier uuid:='f82c6695-961e-4685-bb42-97c42b47ad97';
  intake_run uuid:='83f33fe2-40fa-46bf-9b8a-01ab1979302f';
  fee_run uuid:='74bc35df-7685-4eb9-ba5a-50d652030148';
  stored_case record;
  mapping jsonb;
  fingerprint text;
  next_version integer;
  next_run uuid;
  evidence jsonb;
  outcome jsonb;
  gap_count integer;
begin
  if (select count(*) from pipeline.brain_requalify_fee_intake_owners)<>53
    or security.brain_requalify_owner_v1('0e1532b8-de30-4761-87fe-460684608633','fees') is distinct from 'FI'
    or security.brain_requalify_owner_v1('fac03540-a412-4c76-a5ab-cd338d7760db','intakes') is distinct from 'MAP1'
    or security.brain_requalify_owner_v1('1719c3ba-1ddf-483e-935e-c750124ba99c','fees') is distinct from 'MAP2'
    or security.brain_requalify_owner_v1(sydney,'english') is distinct from 'ENG'
    or security.brain_requalify_owner_v1(sydney,'entry') is distinct from 'AER2'
    or security.brain_requalify_owner_v1('0e1532b8-de30-4761-87fe-460684608633','entry') is distinct from 'AER'
    or (select count(*) from pipeline.brain_requalify_entry_owners where owner_code='AER2')<>14 then
    raise exception 'DEVC: the fixed owner list lost a COORD-295 override or differed from the authoritative AER2 assignment';
  end if;
  evidence:=security.brain_requalify_refusal_evidence_v1(earlier);
  if evidence->>'version' is distinct from '13' or jsonb_array_length(evidence->'disagreeing_cases')<>8
    or not exists(select from jsonb_array_elements(evidence->'disagreeing_cases') c
      where c ?& array['course_id','expected','observed','evidence_id','sha256']) then
    raise exception 'DEVC: exact refused Sydney comparison evidence was omitted';
  end if;
  for stored_case in select q.* from pipeline.workflow_requalifications q where q.run_id in (intake_run,fee_run)
  loop
    outcome:=security.uni_adapter_mapping_qualify_v2(stored_case.provider_id,stored_case.draft_version,stored_case.job_id,
      'DEVC rolled-back comparison evidence',stored_case.result#>>'{hold_evidence,baseline}');
    if not exists(select from jsonb_array_elements(outcome#>array['refusal_cases',stored_case.module]) c
      join pipeline.evidence_artifacts e on e.id::text=c->>'evidence_id' and e.content_hash=c->>'sha256'
      join catalogue.courses course on course.id::text=c->>'course_id' and course.provider_id=stored_case.provider_id
      where c->>'reason'=case stored_case.module when 'fees' then 'fee_period_differs' else 'missing_admitted_dates' end
        and c->'expected' is distinct from c->'observed') then
      raise exception 'DEVC: missing exact current evidence for % refusal %: %',stored_case.module,stored_case.run_id,outcome;
    end if;
    update pipeline.workflow_requalifications set result=jsonb_set(result,'{hold_evidence}',outcome)
      where run_id=stored_case.run_id;
    if security.brain_requalify_refusal_evidence_v1(stored_case.run_id)->'disagreeing_cases'
        is distinct from outcome#>array['refusal_cases',stored_case.module] then
      raise exception 'DEVC: the queue did not retain exact field qualification output';
    end if;
  end loop;
  if position('security.brain_requalify_refusal_ingest_v1(' in
     pg_get_functiondef('security.brain_tick_v1()'::regprocedure))=0 then
    raise exception 'DEVC: the existing D68 target does not call the refusal detector';
  end if;
  loop
    exit when coalesce((security.brain_requalify_refusal_ingest_v1(200)->>'opened')::integer,0)=0;
  end loop;
  select count(*) into gap_count from pipeline.brain_requalify_refusal_records;
  perform security.brain_requalify_refusal_ingest_v1(200);
  if (select count(*) from pipeline.brain_requalify_refusal_records)<>gap_count
    or not exists(select from pipeline.brain_requalify_refusal_records r
      join pipeline.brain_gap_progress p on p.gap_id=r.gap_id where r.run_id=earlier and r.owner_code='ENG')
    or not exists(select from pipeline.brain_requalify_owner_queue q where q.provider_id=sydney and q.module='english'
      and q.draft_version>=13 and q.owner_code='ENG') then
    raise exception 'DEVC: the detector duplicated a version or lost the owning queue';
  end if;
  if not exists(select from pipeline.brain_requalify_owner_queue q
    where q.provider_id='551383f9-7732-4588-a843-dd2b97c13f6f' and q.module='intakes'
      and q.draft_version=2 and q.resolved_by_run='0477459c-c640-4935-bfec-6b9df76ab313' and q.resolved_at is not null) then
    raise exception 'DEVC: UniSQ intake v3 passed, but the owning queue still asks for the old refused case';
  end if;
  if not exists(select from security.brain_requalify_owner_items_v1(200) q where q.recipient='ENG'
    and q.body->>'provider_id'=sydney::text and q.body->>'module'='english'
    and q.msg_id='BRAIN-D60-'||sydney||'-english-'||(q.body->>'draft'))
    or exists(select from security.brain_requalify_owner_items_v1(200) q
    where q.body->>'provider_id'='551383f9-7732-4588-a843-dd2b97c13f6f' and q.body->>'module'='intakes')
    or has_function_privilege('authenticated','security.brain_requalify_owner_items_v1(integer,text)','execute') then
    raise exception 'DEVC: pending relay projection misrouted, repeated resolved work, or widened access';
  end if;
  if exists(select from security.brain_requalify_owner_items_v1(1) a
    cross join lateral security.brain_requalify_owner_items_v1(1,a.msg_id) b where b.msg_id<=a.msg_id) then
    raise exception 'DEVC: owner relay pages did not advance through unique message IDs';
  end if;

  select v.mapping into strict mapping from pipeline.uni_adapter_mapping_versions v
    where v.provider_id=sydney and v.version=13;
  fingerprint:=security.workflow_requalify_input_fingerprint_v1(sydney,'english',mapping,null);
  if security.workflow_requalify_input_fingerprint_v1(sydney,'english',mapping||'{"fee":{"changed":true}}',null) is distinct from fingerprint
    or security.workflow_requalify_input_fingerprint_v1(sydney,'english',jsonb_set(mapping,'{english,candidate_revision}','1'),null) is not distinct from fingerprint then
    raise exception 'DEVC: deduplication ignores module changes or reacts to an unrelated field';
  end if;
  update pipeline.workflow_requalifications set result=result||jsonb_build_object('input_fingerprint',fingerprint) where run_id=earlier;
  select max(v.version)+1 into strict next_version from pipeline.uni_adapter_mapping_versions v where v.provider_id=sydney;
  insert into pipeline.uni_adapter_mapping_versions(provider_id,version,mapping,state,reason,source_ref,created_by)
    values(sydney,next_version,mapping,'draft','Requalify duplicate refusal fixture','DEVC rollback fixture','fixture');
  insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id)
    values(sydney,'scheduled','DEVC refusal fixture','university.requalify',1,'university',sydney) returning id into next_run;
  insert into pipeline.workflow_requalifications(provider_id,draft_version,module,mapping_sha256,run_id)
    values(sydney,next_version,'english',encode(sha256(convert_to(mapping::text,'UTF8')),'hex'),next_run);
  outcome:=security.workflow_requalify_unchanged_refusal_v1(next_run,mapping,null);
  if outcome->>'reason' is distinct from 'UNCHANGED_EVIDENCE_REFUSAL'
    or exists(select from pipeline.workflow_requalifications q where q.run_id=next_run and q.job_id is not null) then
    raise exception 'DEVC: an unchanged refused mapping submitted another reader job';
  end if;
end $proof$;

do $done$ begin raise exception 'CF-DBTEST-PASSED DEVC refusal routing (exact cases, C295 owners, one work item, unchanged evidence held)'; end $done$;
