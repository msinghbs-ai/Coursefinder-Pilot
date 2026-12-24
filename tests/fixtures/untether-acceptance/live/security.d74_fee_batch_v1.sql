CREATE OR REPLACE FUNCTION security.d74_fee_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  batch uuid;
  selected jsonb;
  requests jsonb;
  written jsonb;
  fenced jsonb;
  source uuid;
  courses uuid[];
  item record;
  writer_row jsonb;
  event_id bigint;
  disposition text;
  expected jsonb;
  sup record; sup_result jsonb:='{}'::jsonb; sup_one jsonb; sup_before jsonb; sup_n integer;  -- s1805
begin
  if not pg_try_advisory_xact_lock(security.course_fee_writer_key_v1(p_provider)) then return jsonb_build_object('state','busy'); end if;
  if not security.d74_job_mapping_qualified_v1(p_provider,p_job,'fees') then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;  -- s1811 (item 9)
  -- CF-247 PR N: no prior-batch gate; a university's writes stop only by its invalid share (security.d74_write_stop_v1) or the row holds below
  if security.d74_write_stop_v1(p_provider,'fees',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'fees',p_year));
  end if;
  -- CF-247 PR L: the page proofs are made in stored chunks first (claimed here, proved by the d74-proof-chunks target)
  if not security.d74_proof_ready_v1(p_provider,p_job,'fees',p_year) then  -- CF-247 PR N: the database pages only (container pages are not proved again)
    return security.d74_proof_claim_v1(p_provider,p_job,'fees',p_year);
  end if;
  with proofs as (
    select p.* from security.d74_fee_proofs_pick_v1(p_provider,p_job,p_year) p  -- PR-A A5: with the printed period; PR J: from candidates or D74
      where security.admit_row_take_v1(p_provider,p_job,'fees',p_year,p.evidence_id,p.row_number,p.course_id,p.quote)  -- CF-247 s1944: the fast path's scope; unchanged already-filled rows rest
        and (security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'fees',p.evidence_id,p.row_number) or security.d74_row_retry_due_v1(p_provider,p_job,'fees',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) or security.d74_row_verdict_changed_v1(p_provider,'fees',p_year,p.evidence_id,p.row_number,p.reason) /* CF-247 s2009 */ or security.admit_row_rewrite_due_v1(p_provider,'fees',p_year,p.evidence_id,p.row_number,p.course_id) or not security.d74_row_unchanged_v1(p_provider,p_job,'fees',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) and not exists(select from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id=d.batch_id
        where b.provider_id=p_provider and b.job_id=p_job and b.field='fees' and b.reporting_year=p_year
          and (d.evidence_id,d.row_number)=(p.evidence_id,p.row_number)))
  ), unique_fees as (
    select p.course_id,(array_agg(p.evidence_id order by p.evidence_id))[1] chosen,count(distinct p.amount) amounts
    from proofs p where p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') group by p.course_id
  )
  select jsonb_agg(to_jsonb(p) order by p.evidence_id),
    array_agg(distinct p.course_id) filter(where p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES'))
    into selected,courses
  from (select v.evidence_id,v.row_number,v.course_id,v.amount,v.quote,v.sha256,v.period,
    case when u.amounts>1 then 'CONFLICTING_VERIFIED_AMOUNTS'
      when u.chosen is distinct from v.evidence_id and v.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') then 'DUPLICATE_VERIFIED_FEE'
      else v.reason end reason
    from proofs v left join unique_fees u on u.course_id=v.course_id and v.reason in ('ROW_VERIFIED','ROW_SUPERSEDES')
    order by v.evidence_id limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.field_rows_per_batch',40)::integer))) p;
  if selected is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_FEE_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'fees',p_year,'running') returning id into batch;
  if cardinality(courses)>0 then
    fenced:=security.mdg_governed_begin_v1('d74:'||batch,courses,array['fees'],null);
    source:=security.coverage_sweep_source(p_provider);
    -- PR-A A5: the fee is written with the period it was printed with (security.fee_annualise_v1 keeps it as printed)
    select jsonb_agg(jsonb_build_object('course_id',p.course_id,'amount',p.amount,'audience','international',
      'fee_type','provider_current_tuition','fee_year',p_year,'period',p.period,'currency_code','AUD',
      'source_id',source,'evidence_id',p.evidence_id,'row_text',p.quote,
      'source_fee_key',upper(c.course_code)||':d74:'||p_year,
      'notes',case when security.fee_basis_family_v1(p.period)='annual' then 'D74 quote-backed annual international fee'
        else 'D74 quote-backed international fee per '||security.fee_basis_family_v1(p.period)||', as printed' end,
      'confidence',security.pipeline_num_v1('structured_intake.confidence_verified',0.9),
      'course_years',case lower(c.duration_unit) when 'years' then c.duration_value
        when 'semesters' then c.duration_value/2 when 'months' then c.duration_value/12
        when 'weeks' then c.duration_value/52 end) order by p.evidence_id)
      into requests
    from jsonb_to_recordset(selected) p(course_id uuid,amount numeric,evidence_id uuid,quote text,reason text,period text)
    join catalogue.courses c on c.id=p.course_id
    where p.reason='ROW_VERIFIED' and source is not null and c.course_code is not null
      and not exists(select from catalogue.course_fees f where f.course_id=p.course_id
        and (f.status='active' and f.audience='international' and f.fee_year=p_year
          or f.source_id=source and f.source_fee_key=upper(c.course_code)||':d74:'||p_year
            and not (f.status='superseded' and security.admit_fee_restorable_v1(p.course_id,p_year))));  -- s1957: the engine's own superseded row is restored
    if requests is not null then written:=security.native_fee_admit_v1(requests,fenced,'d74:'||batch); end if;
    -- s1805 (COORD-20261208-426 item 6): a different proven amount supersedes the live row. The new row is admitted under its own key, then the old row is
    -- superseded; if either step does not happen, both roll back (a live value is never removed without its replacement)
    for sup in select p.course_id,p.amount,p.evidence_id,p.quote,p.period,c.course_code,
        case lower(c.duration_unit) when 'years' then c.duration_value when 'semesters' then c.duration_value/2 when 'months' then c.duration_value/12
          when 'weeks' then c.duration_value/52 end course_years
      from jsonb_to_recordset(selected) p(course_id uuid,amount numeric,evidence_id uuid,quote text,reason text,period text)
      join catalogue.courses c on c.id=p.course_id
      where p.reason='ROW_SUPERSEDES' and source is not null and c.course_code is not null
    loop
      begin
        select coalesce(jsonb_agg(to_jsonb(f) order by f.id),'[]'::jsonb) into sup_before from catalogue.course_fees f
          where f.course_id=sup.course_id and f.status='active' and f.audience='international' and f.fee_year=p_year and f.fee_type='provider_current_tuition';
        sup_one:=security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id',sup.course_id,'amount',sup.amount,'audience','international',
          'fee_type','provider_current_tuition','fee_year',p_year,'period',sup.period,'currency_code','AUD','source_id',source,'evidence_id',sup.evidence_id,
          'row_text',sup.quote,'source_fee_key',upper(sup.course_code)||':d74:'||p_year||':'||left(sup.evidence_id::text,8),
          'notes','D74 quote-backed international fee, as printed (supersedes a different live amount, s1805)',
          'confidence',security.pipeline_num_v1('structured_intake.confidence_verified',0.9),'course_years',sup.course_years)),fenced,'d74:'||batch)->'rows'->0;
        if sup_one->>'outcome'='admitted' then
          update catalogue.course_fees f set status='superseded',updated_at=now(),
            notes=left(coalesce(f.notes,'')||' | superseded by D74 fee '||(sup_one->>'fee_id')||' (s1805 supersede_if_differs) '||to_char(now(),'YYYY-MM-DD'),1000)
            where f.course_id=sup.course_id and f.status='active' and f.audience='international' and f.fee_year=p_year
              and f.fee_type='provider_current_tuition' and f.id<>(sup_one->>'fee_id')::uuid;
          get diagnostics sup_n=row_count;
          if sup_n=0 or sup_n<>jsonb_array_length(sup_before) then raise exception 's1805: the live fee was not superseded'; end if;
          insert into pipeline.field_supersessions(field,provider_id,course_id,batch_id,superseded_row_ids,new_row_id,mode,before,after_evidence_id,quote)
            values('fees',p_provider,sup.course_id,batch,array(select (x->>'id')::uuid from jsonb_array_elements(sup_before) x),(sup_one->>'fee_id')::uuid,
                   'new_row',sup_before,sup.evidence_id,sup.quote);
        end if;
        sup_result:=sup_result||jsonb_build_object(sup.course_id::text,sup_one||jsonb_build_object('before',sup_before));
      exception when others then
        sup_result:=sup_result||jsonb_build_object(sup.course_id::text,jsonb_build_object('outcome','held','reason','supersede_rolled_back','detail',left(sqlerrm,200)));
      end;
    end loop;
    perform security.mdg_governed_end_v1(fenced,'d74_fees');
  end if;
  for item in select * from jsonb_to_recordset(selected) p(evidence_id uuid,row_number bigint,course_id uuid,
    amount numeric,quote text,sha256 text,reason text,period text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='ROW_SUPERSEDES' then  -- s1805
      sup_one:=sup_result->(item.course_id::text);
      disposition:=case when source is null then 'NATIVE_SOURCE_MISSING'
        when sup_one is null then 'NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING'
        when sup_one->>'outcome'='admitted' then 'ADMITTED'
        when sup_one->>'outcome'='unchanged' then 'FIELD_ALREADY_FILLED'
        when sup_one->>'reason'='supersede_rolled_back' then 'SUPERSEDE_ROLLED_BACK'
        when sup_one->>'reason'='identity_gate' then 'NATIVE_FEE_IDENTITY_HELD'
        when sup_one->>'reason'='refused_by_lock_or_fence' then 'NATIVE_FEE_LOCK_OR_FENCE'
        when sup_one->>'reason'='source_not_approved' then 'NATIVE_FEE_SOURCE_NOT_APPROVED'
        when sup_one->>'reason'='vet_row' then 'NATIVE_FEE_VET_ROW'
        else 'NATIVE_FEE_ROW_REFUSED' end;
      if disposition='ADMITTED' then
        insert into pipeline.admin_control_events(area,action,target,detail)
          select 'fees','pilot_write_v1',sup_one->>'fee_id',jsonb_build_object('contract','pilot_write_v1','by','D74',
            'method','row_verified','table','catalogue.course_fees','row_id',sup_one->>'fee_id','provider_id',p_provider,
            'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,'write','supersede','quote',item.quote,
            'before',sup_one->'before',
            'after',jsonb_build_object('course_id',item.course_id,'fee_year',p_year,'audience','international',
              'fee_type','provider_current_tuition','amount',nf.amount,'basis',nf.basis,
              'currency_code','AUD','status','active','source_id',source,'evidence_id',item.evidence_id),
            'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
          from pipeline.evidence_artifacts e join catalogue.course_fees nf on nf.id=(sup_one->>'fee_id')::uuid
          where e.id=item.evidence_id and e.content_hash=item.sha256
          returning id into event_id;
        if event_id is null then disposition:='SUPERSEDE_RECEIPT_MISSING'; end if;
      end if;
    end if;
    if disposition='ROW_VERIFIED' then
      select x into writer_row from jsonb_array_elements(written->'rows') x
        where x->>'course_id'=item.course_id::text;
      disposition:=case when source is null then 'NATIVE_SOURCE_MISSING'
        when writer_row is null and exists(select from catalogue.course_fees f
          where f.course_id=item.course_id and f.status='active' and f.audience='international' and f.fee_year=p_year)
          then 'FIELD_ALREADY_FILLED'
        when writer_row is null then 'NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING'
        when writer_row->>'outcome'='admitted' then 'ADMITTED'
        when writer_row->>'reason'='identity_gate' then 'NATIVE_FEE_IDENTITY_HELD'
        when writer_row->>'reason'='refused_by_lock_or_fence' then 'NATIVE_FEE_LOCK_OR_FENCE'
        when writer_row->>'reason'='source_not_approved' then 'NATIVE_FEE_SOURCE_NOT_APPROVED'
        when writer_row->>'reason'='vet_row' then 'NATIVE_FEE_VET_ROW'
        when writer_row->>'outcome'='failed' and security.admit_write_transient_v1(writer_row->>'sqlstate')
          then security.admit_transient_reason_v1(p_provider,p_job,'fees',p_year,item.evidence_id,item.row_number)  -- s1957
        else 'NATIVE_FEE_ROW_REFUSED' end;
      if disposition='ADMITTED' then
        select security.fee_annualise_v1(item.amount,item.period,null,(x->>'course_years')::numeric)  -- PR-A A5: the printed period
          into strict expected from jsonb_array_elements(requests) x where x->>'course_id'=item.course_id::text;
        insert into pipeline.admin_control_events(area,action,target,detail)
          select 'fees','pilot_write_v1',writer_row->>'fee_id',jsonb_build_object('contract','pilot_write_v1','by','D74',
            'method','row_verified','table','catalogue.course_fees','row_id',writer_row->>'fee_id','provider_id',p_provider,
            'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,'write','insert','quote',item.quote,
            'restored',(select rf.created_at<now() from catalogue.course_fees rf where rf.id=(writer_row->>'fee_id')::uuid),  -- s1957
            'after',jsonb_build_object('course_id',item.course_id,'fee_year',p_year,'audience','international',
              'fee_type','provider_current_tuition','amount',expected->'amount','basis',expected->'basis',
              'currency_code','AUD','status','active','source_id',source,'evidence_id',item.evidence_id),
            'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
          from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
          returning id into strict event_id;
      end if;
    end if;
    insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,receipt_id,proof_ok,proposed_value,writer_reason)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,
      item.reason in ('ROW_VERIFIED','ROW_SUPERSEDES','FIELD_ALREADY_FILLED'),jsonb_build_object('fee_year',p_year,'amount',item.amount,'currency_code','AUD',
        'basis',coalesce(security.fee_annualise_v1(item.amount,item.period,null,null)->>'basis','annual'),'period',item.period,
        'audience','international','fee_type','provider_current_tuition','status','active')
      ||jsonb_build_object('year_source',security.d74_year_source_evidence_v2(p_provider,p_job,'fees',p_year,item.evidence_id,item.quote)),  -- s1801 (R5); PR-A A4
      -- D74 fixes (11 Dec 2026, item 1): the writer's own outcome and reason, kept beside the disposition
      left(case item.reason when 'ROW_SUPERSEDES' then nullif(concat_ws(':',sup_one->>'outcome',sup_one->>'reason'),'')
        when 'ROW_VERIFIED' then nullif(concat_ws(':',writer_row->>'outcome',writer_row->>'reason'),'') end,500));  -- fixed: the stored reason's length
  end loop;
  update pipeline.d74_field_batches b
    set publication=jsonb_build_object('readback',written->'readback','native_counts',written->'counts')
    where b.id=batch;
  return security.d74_batch_readback_v1(batch);
end $function$
