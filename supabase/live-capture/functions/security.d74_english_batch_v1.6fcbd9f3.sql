CREATE OR REPLACE FUNCTION security.d74_english_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  batch uuid;
  item record;
  selected jsonb;
  admitted uuid[]:='{}';
  extractor text;
  result jsonb;
  row_id uuid;
  source uuid;
  test_id uuid;
  event_id bigint;
  disposition text;
  components jsonb;
  previous_extractor text:=coalesce(current_setting('cf.elr_extractor',true),'');
  sup_before jsonb;  -- s1805
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-english:'||p_provider)) then return jsonb_build_object('state','busy'); end if;
  if not security.d74_job_mapping_qualified_v1(p_provider,p_job) then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;  -- s1811 (item 9)
  -- CF-247 PR N: no prior-batch gate; a university's writes stop only by its invalid share (security.d74_write_stop_v1) or the row holds below
  if security.d74_write_stop_v1(p_provider,'english',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'english',p_year));
  end if;
  -- CF-247 PR L: the page proofs are made in stored chunks first (claimed here, proved by the d74-proof-chunks target)
  if not security.d74_proof_ready_v1(p_provider,p_job,'english',p_year) then  -- CF-247 PR N: the database pages of every kind (English tests on every page)
    return security.d74_proof_claim_v1(p_provider,p_job,'english',p_year);
  end if;
  with pending as (
    select p.* from security.d74_english_proofs_pick_v1(p_provider,p_job,p_year) p  -- s1843: with the bands; PR J: from candidates or D74
    where security.admit_row_take_v1(p_provider,p_job,'english',p_year,p.evidence_id,p.row_number,p.course_id,p.quote)  -- CF-247 s1944: the fast path's scope; unchanged already-filled rows rest
      and (security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'english',p.evidence_id,p.row_number) or security.d74_row_retry_due_v1(p_provider,p_job,'english',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) or not security.d74_row_unchanged_v1(p_provider,p_job,'english',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) and not exists(
      select from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id=d.batch_id
      where (b.provider_id,b.job_id,b.field,b.reporting_year)=(p_provider,p_job,'english',p_year)
        and (d.evidence_id,d.row_number)=(p.evidence_id,p.row_number)))
  ), resolved as (
    select p.course_id,(array_agg(p.evidence_id order by p.evidence_id))[1] chosen,
      count(distinct (p.overall,p.components)) readings
    from pending p where p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') group by p.course_id
  ), picked as (
    select p.evidence_id,p.row_number,p.course_id,p.overall,p.minimum_band,p.quote,p.sha256,p.components,
      case when r.readings>1 then 'CONFLICTING_VERIFIED_IELTS'
        when p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') and r.chosen<>p.evidence_id then 'DUPLICATE_VERIFIED_IELTS'
        else p.reason end reason
    from pending p left join resolved r on r.course_id=p.course_id and p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES')
    order by p.evidence_id
    limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.field_rows_per_batch',40)::integer))
  )
  select jsonb_agg(to_jsonb(p) order by p.evidence_id) into selected
  from picked p;
  -- s1844: with no IELTS row pending, the page's other tests (PTE, TOEFL_IBT, OET) the provider's english.tests names
  if selected is null then return security.d74_english_test_batch_v1(p_provider,p_job,p_year,p_limit); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'english',p_year,'running') returning id into batch;
  select t.id into strict test_id from ref.english_tests t where t.code='IELTS';
  extractor:='d74-row-verified-'||batch;
  for item in select * from jsonb_to_recordset(selected) p(evidence_id uuid,row_number bigint,course_id uuid,
    overall numeric,minimum_band numeric,quote text,sha256 text,reason text,components jsonb)
  loop
    disposition:=item.reason;
    event_id:=null;
    -- s1805 (COORD-20261208-426 item 6): the course's IELTS row is updated in place (one row per course and test; the consumer table's key is not changed),
    -- its old values and evidence kept in pipeline.field_supersessions and the receipt; anything not done rolls back
    if disposition='ROW_SUPERSEDES' then
      begin
        components:=coalesce(item.components,jsonb_build_object('listening',item.minimum_band,'reading',item.minimum_band,'writing',item.minimum_band,'speaking',item.minimum_band));  -- s1843
        sup_before:=null; row_id:=null;
        select to_jsonb(r) into sup_before from catalogue.course_english_requirements r
          where r.course_id=item.course_id and r.english_test_id=test_id and r.status='active';
        if not exists(select from pipeline.coverage_course_pages p join pipeline.evidence_artifacts e
            on e.id=item.evidence_id and e.content_hash=item.sha256 and e.source_url=p.url where p.course_id=item.course_id
            and p.provider_id=p_provider and p.status='bound' and p.read_status='read') then  -- D74 fixes (11 Dec 2026, item 3)
          disposition:='ELR_NATIVE_EVIDENCE_UNBOUND';
        elsif sup_before is null then
          disposition:='ROW_VERIFIED';  -- the IELTS row is gone: the ordinary path below decides
        elsif (sup_before->>'overall_score')::numeric=item.overall and sup_before->'component_scores'=components then
          disposition:='FIELD_ALREADY_FILLED';
        elsif exists(select from pipeline.manual_locks l where l.entity='course' and l.entity_id=item.course_id
            and l.field in ('english','english_requirements','course_english','all')) then
          disposition:='MANUAL_LOCK';
        else
          source:=security.coverage_sweep_source(p_provider);
          if source is null then
            disposition:='NATIVE_SOURCE_MISSING';
          else
            update catalogue.course_english_requirements r set overall_score=item.overall,component_scores=components,evidence_id=item.evidence_id,
                source_id=source,source_requirement_key='d74:'||item.evidence_id,
                confidence=security.pipeline_num_v1('structured_intake.confidence_verified',0.9),last_verified_at=now(),
                notes=left(coalesce(r.notes,'')||' | superseded in place by D74 (s1805 supersede_if_differs) '||to_char(now(),'YYYY-MM-DD'),1000)
              where r.id=(sup_before->>'id')::uuid and r.status='active' and r.overall_score is not distinct from (sup_before->>'overall_score')::numeric
                and r.component_scores is not distinct from sup_before->'component_scores'
              returning r.id into row_id;
            if row_id is null then raise exception 's1805: the IELTS row was not updated (lock, gate or change)'; end if;
            insert into pipeline.field_supersessions(field,provider_id,course_id,batch_id,superseded_row_ids,new_row_id,mode,before,after_evidence_id,quote)
              values('english',p_provider,item.course_id,batch,array[row_id],row_id,'in_place',sup_before,item.evidence_id,item.quote);
            insert into pipeline.admin_control_events(area,action,target,detail)
              select 'english','pilot_write_v1',row_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
                'method','row_verified','table','catalogue.course_english_requirements','row_id',row_id,
                'provider_id',p_provider,'course_id',item.course_id,'source_id',source,
                'batch',batch,'reader_job_id',p_job,'write','supersede','quote',item.quote,'before',sup_before,
                'after',jsonb_build_object('course_id',item.course_id,'english_test_id',test_id,
                  'overall_score',item.overall,'component_scores',components,'status','active',
                  'source_id',source,'evidence_id',item.evidence_id),
                'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
              from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
              returning id into strict event_id;
            admitted:=array_append(admitted,item.course_id);
            disposition:='ADMITTED';
          end if;
        end if;
      exception when others then
        event_id:=null; row_id:=null;
        disposition:='SUPERSEDE_ROLLED_BACK';
      end;
    end if;
    if disposition='ROW_VERIFIED' then
      begin
        if not exists(select from pipeline.coverage_course_pages p join pipeline.evidence_artifacts e
            on e.id=item.evidence_id and e.content_hash=item.sha256 and e.source_url=p.url where p.course_id=item.course_id
            and p.provider_id=p_provider and p.status='bound' and p.read_status='read') then  -- D74 fixes (11 Dec 2026, item 3)
          disposition:='ELR_NATIVE_EVIDENCE_UNBOUND';
        elsif exists(select from catalogue.course_english_requirements r where r.course_id=item.course_id and r.status='active') then
          disposition:='FIELD_ALREADY_FILLED';
        elsif exists(select from pipeline.manual_locks l where l.entity='course' and l.entity_id=item.course_id
            and l.field in ('english','english_requirements','course_english')) then
          disposition:='MANUAL_LOCK';
        else
          -- The proof requires explicit all-band language, so these are minimum scores in each of the four components.
          components:=coalesce(item.components,jsonb_build_object('listening',item.minimum_band,'reading',item.minimum_band,
            'writing',item.minimum_band,'speaking',item.minimum_band));  -- s1843: the bands as proved
          perform set_config('cf.elr_extractor',extractor,true);
          result:=security.elr_det_record_v1(jsonb_build_array(jsonb_build_object(
            'course_id',item.course_id,'evidence_id',item.evidence_id,'sha256',item.sha256,
            'readings',jsonb_build_array(jsonb_build_object('key','ielts','quote',item.quote,
              'value',jsonb_build_object('overall',item.overall,'components',components),
              'strength','stated_minimum')))),'d74:'||batch);
          perform set_config('cf.elr_extractor',previous_extractor,true);
          if result->>'rows_written'='1' then
            select r.id,r.source_id into strict row_id,source
            from catalogue.course_english_requirements r
            where (r.course_id,r.english_test_id,r.evidence_id)=(item.course_id,test_id,item.evidence_id)
              and r.status='active' and r.overall_score=item.overall and r.component_scores=components;
            insert into pipeline.admin_control_events(area,action,target,detail)
              select 'english','pilot_write_v1',row_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
                'method','row_verified','table','catalogue.course_english_requirements','row_id',row_id,
                'provider_id',p_provider,'course_id',item.course_id,'source_id',source,
                'batch',batch,'reader_job_id',p_job,'write','insert','quote',item.quote,
                'after',jsonb_build_object('course_id',item.course_id,'english_test_id',test_id,
                  'overall_score',item.overall,'component_scores',components,'status','active',
                  'source_id',source,'evidence_id',item.evidence_id),
                'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
              from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
              returning id into strict event_id;
            admitted:=array_append(admitted,item.course_id);
            disposition:='ADMITTED';
          else
            disposition:=case when result->>'review'='1' then 'ELR_LAYER4_REVIEW'
              when result->>'held'='1' then 'ELR_NATIVE_ADMISSION_HELD'
              else 'ELR_NATIVE_ROW_REFUSED' end;
          end if;
        end if;
      exception when integrity_constraint_violation or no_data_found then
        event_id:=null;
        disposition:='ELR_NATIVE_ROW_REFUSED';
      end;
    end if;
    insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,receipt_id,proof_ok,proposed_value)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,
      item.reason in ('ROW_VERIFIED','ROW_SUPERSEDES','FIELD_ALREADY_FILLED'),jsonb_build_object('overall_score',item.overall,'component_scores',coalesce(item.components,jsonb_build_object('listening',item.minimum_band,'reading',item.minimum_band,'writing',item.minimum_band,'speaking',item.minimum_band))));
  end loop;
  if cardinality(admitted)>0 then
    update pipeline.d74_field_batches b set publication=security.gdam_publish_v1(admitted,'courses','english') where b.id=batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $function$
