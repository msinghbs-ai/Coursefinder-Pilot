CREATE OR REPLACE FUNCTION security.d74_deadline_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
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
  if not security.d74_job_mapping_qualified_v1(p_provider,p_job) then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;
  -- CF-247 PR N: no prior-batch gate; a university's writes stop only by its invalid share (security.d74_write_stop_v1) or the row holds below
  if security.d74_write_stop_v1(p_provider,'deadline',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'deadline',p_year));
  end if;
  select jsonb_agg(to_jsonb(x) order by x.evidence_id,x.row_number),
    array_agg(distinct x.course_id) filter(where x.reason='ROW_VERIFIED')
    into proof,course_ids from (
      select v.* from security.d74_deadline_proofs_pick_v1(p_provider,p_job,p_year) v  /* PR J part 2: from candidates or D74 */
      where not exists(select from pipeline.d74_row_dispositions seen join pipeline.d74_field_batches prior on prior.id=seen.batch_id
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
