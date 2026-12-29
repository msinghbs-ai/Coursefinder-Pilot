-- CF-247 s2260 Deadline-WriterChecksOwnField (approved by name by COORD-S1 under item 2, release 430 section 2, recorded in
-- V743-DECISION-AUTHORITY.md; general engine change, no screen, no frozen API).
-- The closing-date, duration and delivery writers asked security.d74_job_mapping_qualified_v1 with no field, which demands that one job read the
-- switched-on setup of EVERY module. A university with fees and starts switched on at different versions can never pass, because a job carries
-- one version. The fee, start and English writers already ask for their own module (s1961).
--   Change, one statement in each of three functions; every other line is the live definition, byte for byte:
--   * closing date: the intakes module, the module security.d74_proof_source_v1 already names for it. No intakes setup: the all-module rule as before.
--   * duration and delivery: no mapping module holds them (pipeline.module_registry; d74_proof_source_v1 names none), so the job must have read the
--     switched-on setup of at least one module of this university on the confirmed running build (COORD-S1, 29 Dec 20:30: current, not older). A job no
--     version qualifies is still held as MAPPING_VERSION_NOT_QUALIFIED.
--   Every row check after the gate (own-host evidence and hash, binding, audience, locks, first fill only, write stop) is unchanged.
--   Not changed: security.d74_extra_candidates_v1, which chooses jobs for the scheduled tick, still asks the all-module rule.
-- No catalogue value. G3 untouched. Nothing dropped or deleted. No table, job, setting or schedule. No temporary objects. Spend: none.
-- Replaces: the all-module gate inside security.d74_deadline_batch_v1, security.d74_duration_batch_v1 and security.d74_delivery_batch_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2260-deadline-writer-own-field-contract.spec.mjs; rolled-back database test supabase/tests/s2260_deadline_writer_own_field.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_deadline_batch_v1(uuid,uuid,integer,integer,uuid[])'::regprocedure) is distinct from 'f967c8e937ddb1268e2ae5388e4458c2' then
    raise exception 's2260 pre-flight: security.d74_deadline_batch_v1 is not the live definition this change replaces'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_duration_batch_v1(uuid,uuid,integer,integer)'::regprocedure) is distinct from '76b7d22d3d4c8fd82ce31ebd93c271dc' then
    raise exception 's2260 pre-flight: security.d74_duration_batch_v1 is not the live definition this change replaces'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_delivery_batch_v1(uuid,uuid,integer,integer)'::regprocedure) is distinct from 'e031f567937697437b8a5a7d19d136fa' then
    raise exception 's2260 pre-flight: security.d74_delivery_batch_v1 is not the live definition this change replaces'; end if;
end $pre$;

CREATE OR REPLACE FUNCTION security.d74_deadline_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer, p_courses uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  batch uuid; item record; proof jsonb; fenced jsonb; source uuid; event_id bigint; course_ids uuid[]; admitted_courses uuid[] := '{}';
  disposition text; v_before jsonb; n integer;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-intakes:'||p_provider)) then return jsonb_build_object('state','busy'); end if;  -- the intake rows' own lock
  -- CF-247 s2260 (release 430 s2): the closing date is an intakes field, so the job is asked for the intakes setup only (as d74_proof_source_v1 does);
  -- a university with no intakes setup of its own keeps the all-module rule (null module)
  if not security.d74_job_mapping_qualified_v1(p_provider,p_job,(select s.module from pipeline.mapping_module_state s where s.provider_id=p_provider and s.module='intakes')) then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;
  -- CF-247 PR N: no prior-batch gate; a university's writes stop only by its invalid share (security.d74_write_stop_v1) or the row holds below
  if security.d74_write_stop_v1(p_provider,'deadline',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'deadline',p_year));
  end if;
  select jsonb_agg(to_jsonb(x) order by x.evidence_id,x.row_number),
    array_agg(distinct x.course_id) filter(where x.reason='ROW_VERIFIED')
    into proof,course_ids from (
      select v.* from security.d74_deadline_proofs_pick_v1(p_provider,p_job,p_year) v  /* PR J part 2: from candidates or D74 */
      where (p_courses is null or v.course_id = any (p_courses))  /* CF-247 s2096: a course outside the scope is not taken */
        and not exists(select from pipeline.d74_row_dispositions seen join pipeline.d74_field_batches prior on prior.id=seen.batch_id
        where prior.provider_id=p_provider and prior.job_id=p_job and prior.field='deadline' and prior.reporting_year=p_year
        and (seen.evidence_id,seen.row_number)=(v.evidence_id,v.row_number))
      order by v.evidence_id,v.row_number
      limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.extra_rows_per_batch',40)::integer))
    ) x;
  if proof is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_DEADLINE_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'deadline',p_year,'running') returning id into batch;
  if cardinality(course_ids)>0 then
    fenced:=security.mdg_governed_begin_v1('d74:'||batch,course_ids,array['intakes'],null);
    perform security.mdg_present_v1(fenced);
    source:=security.coverage_sweep_source(p_provider);
  end if;
  for item in select * from jsonb_to_recordset(proof) as r(evidence_id uuid,row_number bigint,course_id uuid,intake_id uuid,deadline date,
    quote text,sha256 text,reason text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='ROW_VERIFIED' and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;
    if disposition='ROW_VERIFIED' then
      begin
        select to_jsonb(i) into v_before from catalogue.course_intakes i
          where i.id=item.intake_id and i.status='active' and i.application_deadline is null for update;
        if v_before is null then
          disposition:='FIELD_ALREADY_FILLED';
        else
          update catalogue.course_intakes i set application_deadline=item.deadline
            where i.id=item.intake_id and i.application_deadline is null;
          get diagnostics n=row_count;
          if n<>1 then raise exception 'A7: the closing date was not stored'; end if;
          insert into pipeline.admin_control_events(area,action,target,detail)
            select 'intakes','pilot_write_v1',item.intake_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
              'method','row_verified','table','catalogue.course_intakes','row_id',item.intake_id,'field','application_deadline',
              'provider_id',p_provider,'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,
              'write','update','quote',item.quote,'before',jsonb_build_object('application_deadline',null),
              'after',jsonb_build_object('application_deadline',item.deadline),
              'intake',jsonb_build_object('intake_year',v_before->'intake_year','start_date',v_before->'start_date','intake_label',v_before->'intake_label'),
              'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
            from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
            returning id into strict event_id;
          admitted_courses:=array_append(admitted_courses,item.course_id);
          disposition:='ADMITTED';
        end if;
      exception when others then
        event_id:=null;
        disposition:='NATIVE_ROW_REFUSED';
      end;
    end if;
    insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,receipt_id,proof_ok,proposed_value)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,
      item.reason in ('ROW_VERIFIED','FIELD_ALREADY_FILLED'),
      jsonb_build_object('intake_id',item.intake_id,'application_deadline',item.deadline,'reporting_year',p_year));
  end loop;
  if fenced is not null then perform security.mdg_governed_end_v1(fenced,'d74_intakes'); end if;
  if cardinality(admitted_courses)>0 then
    update pipeline.d74_field_batches b set publication=security.gdam_publish_v1(
      array(select distinct course from unnest(admitted_courses) course),'courses','intakes') where b.id=batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $function$
;

CREATE OR REPLACE FUNCTION security.d74_duration_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  batch uuid; item record; proof jsonb; source uuid; event_id bigint; admitted_courses uuid[] := '{}'; disposition text; n integer;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-duration:'||p_provider)) then return jsonb_build_object('state','busy'); end if;
  -- CF-247 s2260 (release 430 s2): a duration has no part in a mapping (its words are reader rules, proved by their own fingerprint), so the job must have read
  -- the switched-on setup of at least one module of this university, on the confirmed running build; a job no version qualifies is still held
  if not exists (select from pipeline.mapping_module_state s join pipeline.reader_jobs rj on rj.id=p_job and rj.reader_build=security.reader_build_intended_v1()->>'build'
                  where s.provider_id=p_provider and security.d74_job_mapping_qualified_v1(p_provider,p_job,s.module)) then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;
  -- CF-247 PR N: no prior-batch gate; a university's writes stop only by its invalid share (security.d74_write_stop_v1) or the row holds below
  if security.d74_write_stop_v1(p_provider,'duration',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'duration',p_year));
  end if;
  select jsonb_agg(to_jsonb(x) order by x.evidence_id,x.row_number) into proof from (
      select v.* from security.d74_duration_proofs_pick_v1(p_provider,p_job,p_year) v  /* PR J part 2: from candidates or D74 */
      where not exists(select from pipeline.d74_row_dispositions seen join pipeline.d74_field_batches prior on prior.id=seen.batch_id
        where prior.provider_id=p_provider and prior.job_id=p_job and prior.field='duration' and prior.reporting_year=p_year
        and (seen.evidence_id,seen.row_number)=(v.evidence_id,v.row_number))
      order by v.evidence_id,v.row_number
      limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.extra_rows_per_batch',40)::integer))
    ) x;
  if proof is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_DURATION_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'duration',p_year,'running') returning id into batch;
  source:=security.coverage_sweep_source(p_provider);
  for item in select * from jsonb_to_recordset(proof) as r(evidence_id uuid,row_number bigint,course_id uuid,duration_value numeric,
    duration_unit text,quote text,sha256 text,reason text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='ROW_VERIFIED' and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;
    if disposition='ROW_VERIFIED' then
      begin
        update catalogue.courses c set duration_value=item.duration_value,duration_unit=item.duration_unit
          where c.id=item.course_id and c.duration_value is null;
        get diagnostics n=row_count;
        if n<>1 then
          disposition:='FIELD_ALREADY_FILLED';
        else
          insert into pipeline.admin_control_events(area,action,target,detail)
            select 'courses','pilot_write_v1',item.course_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
              'method','row_verified','table','catalogue.courses','row_id',item.course_id,
              'provider_id',p_provider,'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,
              'write','update','quote',item.quote,'before',jsonb_build_object('duration_value',null,'duration_unit',null),
              'after',jsonb_build_object('duration_value',item.duration_value,'duration_unit',item.duration_unit),
              'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
            from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
            returning id into strict event_id;
          admitted_courses:=array_append(admitted_courses,item.course_id);
          disposition:='ADMITTED';
        end if;
      exception when others then
        event_id:=null;
        disposition:='NATIVE_ROW_REFUSED';
      end;
    end if;
    insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,receipt_id,proof_ok,proposed_value)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,
      item.reason in ('ROW_VERIFIED','FIELD_ALREADY_FILLED'),
      jsonb_build_object('duration_value',item.duration_value,'duration_unit',item.duration_unit));
  end loop;
  if cardinality(admitted_courses)>0 then
    update pipeline.d74_field_batches b set publication=security.gdam_publish_v1(
      array(select distinct course from unnest(admitted_courses) course),'courses','course_facts') where b.id=batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $function$
;

CREATE OR REPLACE FUNCTION security.d74_delivery_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2033: the delivery batch, the duration batch's shape: first fill of catalogue.courses.delivery_mode with a pilot_write_v1 receipt
declare
  batch uuid; item record; proof jsonb; source uuid; event_id bigint; admitted_courses uuid[] := '{}'; disposition text; n integer;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-delivery:'||p_provider)) then return jsonb_build_object('state','busy'); end if;
  -- CF-247 s2260 (release 430 s2): a delivery mode has no part in a mapping (its words are reader rules, proved by their own fingerprint), so the job must have read
  -- the switched-on setup of at least one module of this university, on the confirmed running build; a job no version qualifies is still held
  if not exists (select from pipeline.mapping_module_state s join pipeline.reader_jobs rj on rj.id=p_job and rj.reader_build=security.reader_build_intended_v1()->>'build'
                  where s.provider_id=p_provider and security.d74_job_mapping_qualified_v1(p_provider,p_job,s.module)) then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;
  if security.d74_write_stop_v1(p_provider,'delivery',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'delivery',p_year));
  end if;
  -- the container's proof only: no database reading of the page (CONTAINER_PROOF_NOT_READY holds the job without completing it)
  if security.d74_proof_source_v1(p_provider,p_job,'delivery',p_year) is distinct from 'candidates' then
    return jsonb_build_object('state','held','reason','CONTAINER_PROOF_NOT_READY:'||coalesce(security.d74_proof_source_v1(p_provider,p_job,'delivery',p_year),'none'));
  end if;
  select jsonb_agg(to_jsonb(x) order by x.evidence_id,x.row_number) into proof from (
      select v.* from security.d74_delivery_proofs_from_candidates_v1(p_provider,p_job,p_year) v
      where not exists(select from pipeline.d74_row_dispositions seen join pipeline.d74_field_batches prior on prior.id=seen.batch_id
        where prior.provider_id=p_provider and prior.job_id=p_job and prior.field='delivery' and prior.reporting_year=p_year
        and (seen.evidence_id,seen.row_number)=(v.evidence_id,v.row_number))
      order by v.evidence_id,v.row_number
      limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.extra_rows_per_batch',40)::integer))
    ) x;
  if proof is null then
    -- the job is judged: a marker batch (no rows) keeps the dispatcher from choosing it again (d74_extra_job_completion holds deadline and duration only)
    insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state) values(p_provider,p_job,'delivery',p_year,'done');
    return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_DELIVERY_ROWS');
  end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'delivery',p_year,'running') returning id into batch;
  source:=security.coverage_sweep_source(p_provider);
  for item in select * from jsonb_to_recordset(proof) as r(evidence_id uuid,row_number bigint,course_id uuid,delivery_mode text,quote text,sha256 text,reason text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='ROW_VERIFIED' and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;
    if disposition='ROW_VERIFIED' then
      begin
        update catalogue.courses c set delivery_mode=item.delivery_mode
          where c.id=item.course_id and nullif(btrim(c.delivery_mode), '') is null;
        get diagnostics n=row_count;
        if n<>1 then
          disposition:='FIELD_ALREADY_FILLED';
        else
          insert into pipeline.admin_control_events(area,action,target,detail)
            select 'courses','pilot_write_v1',item.course_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
              'method','row_verified','table','catalogue.courses','row_id',item.course_id,'field','delivery',
              'provider_id',p_provider,'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,
              'write','update','quote',item.quote,'before',jsonb_build_object('delivery_mode',null),
              'after',jsonb_build_object('delivery_mode',item.delivery_mode),
              'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
            from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
            returning id into strict event_id;
          admitted_courses:=array_append(admitted_courses,item.course_id);
          disposition:='ADMITTED';
        end if;
      exception when others then
        event_id:=null;
        disposition:='NATIVE_ROW_REFUSED';
      end;
    end if;
    insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,receipt_id,proof_ok,proposed_value)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,
      item.reason in ('ROW_VERIFIED','FIELD_ALREADY_FILLED'),jsonb_build_object('delivery_mode',item.delivery_mode));
  end loop;
  if cardinality(admitted_courses)>0 then
    update pipeline.d74_field_batches b set publication=security.gdam_publish_v1(
      array(select distinct course from unnest(admitted_courses) course),'courses','course_facts') where b.id=batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $function$
;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_deadline_batch_v1(uuid,uuid,integer,integer,uuid[])'::regprocedure) is distinct from '5a0b9306ce3896465b6846d6a34437c3' then
    raise exception 's2260 read-back: security.d74_deadline_batch_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_duration_batch_v1(uuid,uuid,integer,integer)'::regprocedure) is distinct from '576a6ed691151defb7493eb964df68db' then
    raise exception 's2260 read-back: security.d74_duration_batch_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_delivery_batch_v1(uuid,uuid,integer,integer)'::regprocedure) is distinct from 'e122936d8b618e2007eaf06dff7ed63b' then
    raise exception 's2260 read-back: security.d74_delivery_batch_v1 is not the definition of this change'; end if;
end $post$;
