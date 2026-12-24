-- CF-247 s2182 Untether-Equivalence (UNTETHER-01 §6, approved by name 19 Dec 2026 20:15): three changes in one migration, so the D74 build key
-- moves once (COORD-S1 releases 187 §1 and §2, 189 §1, 190 §1). Defects in the generic writers found by the v7.4.3 acceptance cases T07 and T09
-- (S1-Build-Tests, Pilot #2544 and #2548); no catalogue value.
--   1. T07 (a) (release 187 §1): since s2093 the shared fee writer (security.native_fee_admit_v1) replaces the old value of a slot itself;
--      security.d74_fee_batch_v1 then ran its own replacement (s1805), found no active row left and undid both, so a changed fee was proved and never
--      written (SUPERSEDE_ROLLED_BACK). D74 now still replaces what the shared writer left (another basis of the annual family) and rolls back only
--      when an old value is still live, or when there was none to replace. A live value is still never removed without its replacement.
--   2. T07 (b) (release 187 §2): security.reader_job_admit_fees_v1 (Admit now) asks the level band D74 asks (security.d74_fee_level_reason_v2); a
--      fee outside it is held with D74's registered reason FEE_OUTSIDE_LEVEL_BAND (listed in page_fee_year_held with that reason), never written.
--      A period with no band (FEE_LEVEL_BAND_MISSING, for example a whole-course total) is written as today, as before.
--   3. T09 (release 190 §1): Admit now writes a field only from a reading made with that field's active settings version (or a version with the
--      same settings), the question D74 asks (security.d74_job_mapping_active_v1): fees in reader_job_admit_fees_v1 (the universities left out are
--      listed in mapping_version_held), start dates in security.reader_job_admit_intakes_v1 (reason module_not_active kept). A job whose record
--      names no version for the university is refused, as D74 refuses it.
--   Nothing already live changes: no row is written, withdrawn or moved by this migration; the 373 Admit now fees of 3 Dec jobs that record no
--   version stay as they are (release 190 §1).
--   Live definitions replaced (read 25 Dec 2026 AEDT; the migration stops if any differs):
--       security.d74_fee_batch_v1(uuid, uuid, integer, integer)                        definition md5 76f654e74946fee37d9d469112965512
--       security.reader_job_admit_fees_v1(uuid, jsonb)                                 definition md5 aa0d81858c69b4b4112579dbb7ae1e80
--       security.reader_job_admit_intakes_v1(uuid, jsonb)                              definition md5 c1fabb100d4b29ea04fc222870bd1242
--   Read, not changed: security.d74_fee_level_reason_v2 (md5 190ca5e5193509177399d377a472a396), security.d74_job_mapping_active_v1
--   (md5 b140ee6ef115fc255f182832a76fd54f). Reasons used are already in pipeline.admission_reason_catalogue (FEE_OUTSIDE_LEVEL_BAND,
--   SUPERSEDE_ROLLED_BACK). No table, setting, job or schedule. G3 untouched (no consumer object). Nothing dropped or deleted. No temporary objects.
-- Replaces: the 3 functions listed above, in place
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2182-untether-equivalence-t07-t09-contract.spec.mjs; the acceptance cases T07 and T09 (Pilot #2544, #2548);
--   rolled-back database test supabase/tests/s2182_untether_equivalence_t07_t09.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) <> '76f654e74946fee37d9d469112965512' then
    raise exception 's2182 pre-flight: security.d74_fee_batch_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure)) <> 'aa0d81858c69b4b4112579dbb7ae1e80' then
    raise exception 's2182 pre-flight: security.reader_job_admit_fees_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure)) <> 'c1fabb100d4b29ea04fc222870bd1242' then
    raise exception 's2182 pre-flight: security.reader_job_admit_intakes_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_job_mapping_active_v1(uuid,uuid,text)'::regprocedure)) <> 'b140ee6ef115fc255f182832a76fd54f' then
    raise exception 's2182 pre-flight: security.d74_job_mapping_active_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_fee_level_reason_v2(uuid,numeric,text)'::regprocedure)) <> '190ca5e5193509177399d377a472a396' then
    raise exception 's2182 pre-flight: security.d74_fee_level_reason_v2 differs from the definition read'; end if;
end $pre$;

-- ---- change 1, T07 (a) -----------------------------------------------------------------------------------------------------------------
-- security.d74_fee_batch_v1(uuid, uuid, integer, integer)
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
          -- CF-247 s2182 T07 (a): since s2093 the shared writer may already have replaced the old value of the slot; roll back only when an old value
          -- is still live (or there was none to replace)
          select count(*) into sup_n from catalogue.course_fees f
            where f.status='active' and f.id in (select (x->>'id')::uuid from jsonb_array_elements(sup_before) x);
          if sup_n>0 or jsonb_array_length(sup_before)=0 then raise exception 's1805: the live fee was not superseded'; end if;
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
;

-- ---- changes 2 and 3 (fees), T07 (b) and T09 -------------------------------------------------------------------------------------------
-- security.reader_job_admit_fees_v1(uuid, jsonb)
CREATE OR REPLACE FUNCTION security.reader_job_admit_fees_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- the trusted caller's step after a fields job: each reading whose fee was found and whose CRICOS code is the course's own becomes a row for the native
-- GDAM writer (Stage 3: C26 period, C27 VET, C28 proof, locks, fence, C29, C30); the container never writes canonical data
-- s1604: each row carries the time its page was read (read_at), so a value written after it is kept
-- CF-247 s2151 (release 115b): a reading with year_basis fee_schedule (the page prints no year) is written only when the university's registered fee
-- list proves the year (security.fee_page_schedule_year_v1), marked indicative; both evidence ids are kept in pipeline.fee_page_year_proofs
declare j pipeline.reader_jobs%rowtype; v_rows jsonb; v_held jsonb; v_out jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
  with base as (
    select r.output, r.evidence_id, r.recorded_at, g.course_id, c.provider_id, g.bound_evidence_id, g.bound_url,
           (r.output->'fee'->>'year_basis') is not distinct from 'fee_schedule' sy
      from pipeline.reader_job_item_results r
      -- CF-247 s2167 (release 147): the course's bound page, or the bound page whose switched-on fees view this signed copy is
      join lateral (select g0.course_id, g0.evidence_id bound_evidence_id, g0.url bound_url
                      from pipeline.coverage_course_pages g0 where g0.evidence_id = r.evidence_id and g0.status = 'bound'
                    union all
                    (select g1.course_id, g1.evidence_id, g1.url
                       from (select security.field_view_bound_course_v1('fees', r.job_id, r.evidence_id, r.output) cid) vw
                       join pipeline.coverage_course_pages g1 on g1.course_id = vw.cid and g1.status = 'bound'
                      order by g1.bound_at desc nulls last limit 1)) g on true
      join catalogue.courses c on c.id = g.course_id
     where r.job_id = p_job and r.status = 'ok' and r.output->'fee' is not null and jsonb_typeof(r.output->'fee') = 'object'
       and security.d74_job_mapping_active_v1(c.provider_id, p_job, 'fees')  -- CF-247 s2182 T09: read with the fees settings version that is active
       and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') is not null
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope
       and security.typed_allows_v1(p_job, r.evidence_id, g.course_id, c.provider_id, 'fees', 1, r.output->'fee'->>'amount')  -- CF-247 s1966 part 2
  ), chk as (
    select b.*, case when b.sy then security.fee_page_schedule_year_v1(b.provider_id, b.course_id, (b.output->'fee'->>'year')::int,
                                                                       case when b.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (b.output->'fee'->>'amount')::numeric end) end ck,
           -- CF-247 s2182 T07 (b): the level band D74 asks (security.d74_fee_level_reason_v2); a fee outside it is held, never written
           coalesce(security.d74_fee_level_reason_v2(b.course_id, case when b.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (b.output->'fee'->>'amount')::numeric end,
                                            coalesce(b.output->>'fee_period', 'year')) = 'FEE_OUTSIDE_LEVEL_BAND', false) off_level
      from base b
  )
  select coalesce(jsonb_agg(jsonb_build_object('course_id', k.course_id, 'fee_year', (k.output->'fee'->>'year')::int, 'amount', (k.output->'fee'->>'amount')::numeric,
           'period', coalesce(k.output->>'fee_period', 'year'), 'source_id', security.coverage_sweep_source(k.provider_id), 'evidence_id', k.evidence_id,
           'row_text', k.output->'fee'->>'quote', 'source_fee_key', lower(k.output->>'cricos') || ':international:' || coalesce(k.output->'fee'->>'year', '') || ':' || coalesce(k.output->>'fee_period', 'year') || ':page',
           'read_at', k.recorded_at, 'bound_evidence_id', k.bound_evidence_id,
           'notes', case when k.evidence_id is distinct from k.bound_evidence_id
                         then 'declared fees view of the bound page ' || coalesce(k.bound_url, '') || ' (evidence ' || coalesce(k.bound_evidence_id::text, '')
                              || '), read from the stored copy ' || k.evidence_id::text || ' | ' else '' end
                    || case when k.sy then 'indicative: the course page prints no year; year ' || (k.output->'fee'->>'year') || ' from the university''s fee list '
                                        || (k.ck->>'schedule_key') || ' (evidence ' || (k.ck->>'schedule_evidence_id') || '), which prints the same amount | ' else '' end
                    || 'reader container job ' || p_job::text || ' (' || j.reader_version || '): ' || coalesce(k.output->'fee'->>'quote', ''),
           'year_from_schedule', case when k.sy then k.ck end)) filter (where not k.off_level and (not k.sy or coalesce((k.ck->>'ok')::boolean, false))), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_object('course_id', k.course_id, 'evidence_id', k.evidence_id, 'amount', k.output->'fee'->>'amount',
                                               'reason', case when k.off_level then 'FEE_OUTSIDE_LEVEL_BAND' else k.ck->>'reason' end, 'detail', k.ck->>'detail'))
                  filter (where k.off_level or k.sy and not coalesce((k.ck->>'ok')::boolean, false)), '[]'::jsonb)
    into v_rows, v_held
    from chk k;
  v_out := security.native_fee_admit_v1(v_rows, p_fence, 'reader_job:' || p_job::text);
  insert into pipeline.fee_page_year_proofs as p (fee_id, course_id, fee_year, amount, page_evidence_id, schedule_key, schedule_evidence_id, job_id)
  select distinct on ((x->>'fee_id')::uuid) (x->>'fee_id')::uuid, (w->>'course_id')::uuid, (w->>'fee_year')::int, (w->>'amount')::numeric, (w->>'evidence_id')::uuid,
         w->'year_from_schedule'->>'schedule_key', (w->'year_from_schedule'->>'schedule_evidence_id')::uuid, p_job
    from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) x
    join jsonb_array_elements(v_rows) w on w->>'course_id' = x->>'course_id' and w->>'source_fee_key' = x->>'source_fee_key'
   where jsonb_typeof(w->'year_from_schedule') = 'object' and x->>'outcome' in ('admitted', 'unchanged') and x->>'fee_id' is not null
   order by (x->>'fee_id')::uuid, (w->>'evidence_id')
  on conflict (fee_id) do update set amount = excluded.amount, page_evidence_id = excluded.page_evidence_id, schedule_key = excluded.schedule_key,
                                     schedule_evidence_id = excluded.schedule_evidence_id, job_id = excluded.job_id, recorded_at = now();
  -- CF-247 s2167 (release 147): the rows read from a declared view name both the view copy and the bound page
  return v_out || jsonb_build_object('page_fee_year_held', v_held,
    -- CF-247 s2182 T09: the universities whose readings were not made with their active fees version, so none of their fees was written
    'mapping_version_held', coalesce((select jsonb_agg(distinct m->>'provider_id') from pipeline.reader_job_manifests mf
        cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) m
       where mf.job_id = p_job and pg_input_is_valid(m->>'provider_id', 'uuid')
         and not security.d74_job_mapping_active_v1((m->>'provider_id')::uuid, p_job, 'fees')), '[]'::jsonb),
    'declared_view_rows', coalesce((select jsonb_agg(jsonb_build_object('course_id', w->>'course_id', 'view_evidence_id', w->>'evidence_id',
                                                                        'bound_evidence_id', w->>'bound_evidence_id'))
                                      from jsonb_array_elements(v_rows) w where w->>'evidence_id' is distinct from w->>'bound_evidence_id'), '[]'::jsonb));
end $function$
;

-- ---- change 3 (start dates), T09 -------------------------------------------------------------------------------------------------------
-- security.reader_job_admit_intakes_v1(uuid, jsonb)
CREATE OR REPLACE FUNCTION security.reader_job_admit_intakes_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- the trusted caller's step after a fields job: each dated intake read on the course's own page (bound, its own CRICOS code) of a university whose
-- intakes module is active is admitted once; a date already live is unchanged; Rule B: a month-only reading takes its calendar date only when
-- that date falls in the month the page states (a day is never inferred from a month alone)
declare j pipeline.reader_jobs%rowtype; r record; v_id uuid; v_campus uuid; v_res jsonb; v_out jsonb := '[]'::jsonb; v_n jsonb := '{}'::jsonb; k text; v_courses uuid[] := '{}'; v_mon int;  -- CF-247 s2123
        v_cs text;  -- CF-247 s2127
        v_sample int := security.pipeline_num_v1('gdam.readback_consumer_sample', 50)::int; v_pub jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in
    select g.course_id, c.provider_id, c.course_code, res.evidence_id, x.v, (x.v->>'date')::date d, (x.v->>'year')::int y,
           nullif(btrim(x.v->>'campus'), '') campus, nullif(btrim(coalesce(x.v->>'period', '')), '') period, x.v->>'kind' kind, x.v->>'quote' quote,
           res.output->'intakes' facts, res.output->'international_view' iv,  -- CF-247 s2126
           x.v->'calendar_scope' cscope,  -- CF-247 s2127
           security.d74_job_mapping_active_v1(c.provider_id, p_job, 'intakes') active  -- CF-247 s2182 T09: read with the start dates version that is active
      from pipeline.reader_job_item_results res
      -- CF-247 s2161 (release 142): the course's bound page, or the bound page whose switched-on intakes view this signed copy is
      join lateral (select g0.course_id, g0.url from pipeline.coverage_course_pages g0 where g0.evidence_id = res.evidence_id and g0.status = 'bound'
                    union all
                    select g1.course_id, g1.url
                      from (select security.intake_view_bound_course_v1(res.job_id, res.evidence_id, res.output) cid) vw
                      join pipeline.coverage_course_pages g1 on g1.course_id = vw.cid and g1.status = 'bound') g on true
      join catalogue.courses c on c.id = g.course_id
      cross join lateral jsonb_array_elements(case when jsonb_typeof(res.output->'intakes') = 'array' then res.output->'intakes' else '[]'::jsonb end) with ordinality x(v, ord)
     where res.job_id = p_job and res.status = 'ok' and res.output->>'intake_status' = 'read' and security.intake_read_names_course_v1(g.course_id, c.course_code, res.output, g.url)  -- CF-247 s2156 (release 137)
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope
       and security.typed_allows_v1(p_job, res.evidence_id, g.course_id, c.provider_id, 'intakes', x.ord::int, x.v->>'date')  -- CF-247 s1966 part 2
  loop
    v_res := null; v_id := null; v_campus := null;
    -- CF-247 s2123 (release 111 §1(b)): the one calendar month the entry's own period names, if it names exactly one
    v_mon := (select min(m) from generate_series(1, 12) m
               where lower(coalesce(r.period, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1);
    -- CF-247 s2127 (release 115 item 1(a)): a calendar date (a month or session entry dated from the official calendar, carrying the scope its
    -- configuration declares) stands only for a course whose study level that scope names; otherwise the date is dropped before any write and the
    -- entry is a month-only entry (its month from its own quote when the period names none) under the month-only proofs, or held by the reason.
    -- The stamped scope and the switched-on scope must both prove the level, the same rule as the fill gate (QA HOLD #2464 21:20)
    v_cs := case when r.d is not null
                 then security.intake_calendar_date_fault_v1(r.course_id, r.provider_id,
                        jsonb_build_object('date', r.d, 'kind', r.kind, 'calendar_scope', r.cscope)) end;
    if v_cs is not null then
      r.d := null;
      v_mon := coalesce(v_mon, (select min(m) from generate_series(1, 12) m
                                 where lower(coalesce(r.quote, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1));
    end if;
    if not r.active then v_res := jsonb_build_object('outcome', 'held', 'reason', 'module_not_active');
    elsif v_cs is not null and (r.y is null or v_mon is null) then v_res := jsonb_build_object('outcome', 'held', 'reason', v_cs);
    -- CF-247 s2126 (QA HOLDs #2461 18:27; release 97 §1): a month-only row stands on the read's international view (JSON true) and on the entry's own signed quote or period printing the month followed by exactly the target year, no other year
    elsif r.d is null and r.y is not null and v_mon is not null
          and r.iv is distinct from 'true'::jsonb then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_audience_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null
          and (not (coalesce(r.quote, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M')
                    or coalesce(r.period, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M'))
               or security.intake_commencement_year_proof_v1(r.facts, r.quote, array[r.period], r.y) ? 'hold') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_year_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null then
      -- CF-247 s2123 (release 111 §1(b), 113 §2): a month-only entry is a month-only row, the month and year as printed, no day (Rule B: a day is
      -- never inferred from a month); an active row of the same year and month (dated in it, or undated and labelled with it) is unchanged
      if r.campus is not null then
        select cp.id into v_campus from catalogue.campuses cp where cp.provider_id = r.provider_id and cp.status = 'active' and lower(cp.name) = lower(r.campus) limit 1;
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.intake_year = r.y
         and (extract(month from x.start_date) = v_mon
              or (x.start_date is null and lower(coalesce(x.intake_label, '')) ~ ('\m' || lower(to_char(make_date(2000, v_mon, 1), 'FMMonth')) || '\M')))
         and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(make_date(r.y, v_mon, 1), 'FMMonth YYYY')), null, v_campus, 'active', security.coverage_sweep_source(r.provider_id),
                  r.evidence_id, 0.9, lower(r.course_code) || ':page:month:' || r.y::text || '-' || lpad(v_mon::text, 2, '0') || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'month_only', 'intake_id', v_id, 'month', v_mon, 'year', r.y); v_courses := v_courses || r.course_id;
            -- CF-247 s2126 (QA HOLD #2461 18:27): one reversible receipt for the row on the shared insert path, whichever caller ran the writer
            insert into pipeline.admin_control_events (area, action, target, detail)
            values ('intakes', 'month_only_insert', v_id::text,
                    jsonb_build_object('contract', 'pilot_write_v1', 'table', 'catalogue.course_intakes', 'field', 'intakes', 'write', 'insert', 'row_id', v_id,
                                       'course_id', r.course_id, 'provider_id', r.provider_id, 'job', p_job, 'evidence_id', r.evidence_id, 'month', v_mon, 'year', r.y,
                                       'period', r.period, 'quote', left(r.quote, 300), 'start_date', null, 'reversible', true,
                                       'reverse', jsonb_build_object('deactivate', v_id),
                                       'decision', 'COORD-S1 releases 111 §1(b) and 113 §2: a month-only entry is a month-only row, no day'));
          end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    elsif r.d is null or r.y is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'no_date');
    elsif r.kind = 'month' and lower(coalesce(r.quote, '')) !~ ('\m' || lower(to_char(r.d, 'FMMonth')) || '\M|\m' || lower(to_char(r.d, 'Mon')) || '\M') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'rule_b_month_differs');
    else
      if r.campus is not null then
        select cp.id into v_campus from catalogue.campuses cp where cp.provider_id = r.provider_id and cp.status = 'active' and lower(cp.name) = lower(r.campus) limit 1;
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.start_date = r.d and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(r.d, 'FMMonth')), r.d, v_campus, 'active', security.coverage_sweep_source(r.provider_id), r.evidence_id, 0.9,
                  lower(r.course_code) || ':page:' || r.d::text || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'admitted', 'intake_id', v_id,
    'first_cycle_after',jsonb_build_object('course_id',r.course_id,'intake_year',r.y,
      'intake_label',coalesce(r.period,to_char(r.d,'FMMonth')),'start_date',r.d,'campus_id',v_campus,
      'status','active','source_id',security.coverage_sweep_source(r.provider_id),'evidence_id',r.evidence_id)); v_courses := v_courses || r.course_id; end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'date', r.d, 'campus', r.campus) || v_res
                                        || case when v_cs is not null then jsonb_build_object('calendar_date_dropped', v_cs) else '{}'::jsonb end);  -- CF-247 s2127
    k := v_res->>'outcome' || coalesce(':' || (v_res->>'reason'), '');
    v_n := jsonb_set(v_n, array[k], to_jsonb(coalesce((v_n->>k)::int, 0) + 1));
  end loop;
  v_pub := security.gdam_publish_v1(v_courses, 'courses', 'intakes');
  return jsonb_build_object('job', p_job, 'rows', v_out, 'counts', v_n, 'publish', v_pub,
    'readback', (select jsonb_build_object('sampled', coalesce(sum(z.n), 0), 'by_class', coalesce(jsonb_object_agg(z.c, z.n), '{}'::jsonb)) from (
                   select coalesce(b->>'class', '?') || coalesce(':' || (b->>'reason'), '') c, count(*) n
                     from (select security.intake_readback_v1((x->>'intake_id')::uuid) b
                             from jsonb_array_elements(v_out) x where x->>'outcome' = 'admitted' limit v_sample) s group by 1) z));
end $function$
;

-- read-back inside the transaction: every replaced definition carries its change
do $post$
begin
  if pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure) not like '%s2182 T07 (a)%'
     or pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure) like '%sup_n<>jsonb_array_length(sup_before)%' then
    raise exception 's2182 post-check: d74_fee_batch_v1 lacks the T07 (a) change'; end if;
  if pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure) not like '%d74_fee_level_reason_v2%' then
    raise exception 's2182 post-check: reader_job_admit_fees_v1 lacks the level band'; end if;
  if pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure) not like '%d74_job_mapping_active_v1(c.provider_id, p_job, ''fees'')%' then
    raise exception 's2182 post-check: reader_job_admit_fees_v1 lacks the active version question'; end if;
  if pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure) not like '%d74_job_mapping_active_v1(c.provider_id, p_job, ''intakes'')%' then
    raise exception 's2182 post-check: reader_job_admit_intakes_v1 lacks the active version question'; end if;
end $post$;
