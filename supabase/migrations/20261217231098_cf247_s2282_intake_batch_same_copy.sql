-- CF-247 s2282 Intakes-BatchSameCopyHold (approved by COORD-S1, releases 438 §4 and 462 §5; author lane S1-Build-3; S1-Build numbers, merges and deploys, not before step 1's watch closes).
-- Generic engine: no country, university, address, code or date.
--   Admit now already holds a start that was withdrawn from the very copy it reads (withdrawn_from_this_copy). The dates batch had no such hold: it was stopped only where the withdrawn row
--   carried its own key. A start written by Admit now and then withdrawn came back at the next batch over the same copy.
--   security.d74_intake_batch_v1 now holds it by the same rule and names it WITHDRAWN_FROM_THIS_COPY. A date already withdrawn from a copy is also no longer one of two disagreeing views, so it
--   does not keep the other page's date out. Only the same copy counts: never the date alone, and a newer copy that proves the date may bring it back.
-- Consumer API: untouched (G3). No table, job, schedule or setting; one row in the register of reasons. Nothing dropped or deleted. No temporary objects. Spend: none. No live start is changed.
-- Replaces: security.d74_intake_batch_v1 (two places; every other line is the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2282-intake-batch-same-copy-contract.spec.mjs; acceptance cases T04.12 and T14.9; rolled-back database test supabase/tests/s2282_intake_batch_same_copy.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure) is distinct from 'c5c544f4b196d4adaf5b0ff994ae6f47' then
    raise exception 's2282 pre-flight: security.d74_intake_batch_v1 is not the live definition this change replaces'; end if;
end $pre$;

CREATE OR REPLACE FUNCTION security.d74_intake_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  batch uuid;
  item record;
  proof jsonb;
  fenced jsonb;
  intended jsonb;
  source uuid;
  row_id uuid;
  event_id bigint;
  course_ids uuid[];
  admitted_courses uuid[]:='{}';
  disposition text;
  sup_before jsonb; sup_ids uuid[]; sup_n integer;  -- s1805
  typed_live boolean; disagree jsonb; views jsonb; live_views jsonb;  -- s2180
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-intakes:'||p_provider)) then return jsonb_build_object('state','busy'); end if;
  if not security.d74_job_mapping_qualified_v1(p_provider,p_job,'intakes') then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;  -- s1811 (item 9)
  -- CF-247 PR N: no prior-batch gate; a university's writes stop only by its invalid share (security.d74_write_stop_v1) or the row holds below
  if security.d74_write_stop_v1(p_provider,'intakes',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'intakes',p_year));
  end if;
  -- CF-247 PR L: the page proofs are made in stored chunks first (claimed here, proved by the d74-proof-chunks target)
  if not security.d74_proof_ready_v1(p_provider,p_job,'intakes',p_year) then  -- CF-247 PR N: the database pages only (container pages are not proved again)
    return security.d74_proof_claim_v1(p_provider,p_job,'intakes',p_year);
  end if;
  select jsonb_agg(to_jsonb(x) order by x.evidence_id,x.row_number),
    array_agg(distinct x.course_id) filter(where x.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') or x.reason='FIELD_ALREADY_FILLED' and x.start_date is not null
      and not security.admit_intake_held_v1(x.course_id,p_year,x.campus_id,x.intake_label,x.start_date))  -- s1957
    into proof,course_ids from (
      select v.* from security.d74_intake_proofs_pick_v1(p_provider,p_job,p_year) v  /* PR J part 2: from candidates or D74 */
      where security.admit_intake_rewrite_due_v1(p_provider,p_job,p_year,v.evidence_id,v.row_number,v.course_id,v.campus_id,v.intake_label,v.start_date,v.quote) or  -- s1957: an additional intake
        security.admit_row_take_v1(p_provider,p_job,'intakes',p_year,v.evidence_id,v.row_number,v.course_id,v.quote)  -- CF-247 s1944: the fast path's scope; unchanged already-filled rows rest
        and (security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'intakes',v.evidence_id,v.row_number) or security.d74_row_retry_due_v1(p_provider,p_job,'intakes',p_year,v.evidence_id,v.row_number,v.course_id,v.quote) or security.d74_row_verdict_changed_v1(p_provider,'intakes',p_year,v.evidence_id,v.row_number,v.reason) /* CF-247 s2009 */ or not security.d74_row_unchanged_v1(p_provider,p_job,'intakes',p_year,v.evidence_id,v.row_number,v.course_id,v.quote) and not exists(select from pipeline.d74_row_dispositions seen join pipeline.d74_field_batches prior on prior.id=seen.batch_id
        where prior.provider_id=p_provider and prior.job_id=p_job and prior.field='intakes' and prior.reporting_year=p_year
        and (seen.evidence_id,seen.row_number)=(v.evidence_id,v.row_number)))
      order by v.evidence_id,v.row_number
      limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.intake_rows_per_batch',40)::integer))
    ) x;
  if proof is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_INTAKE_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'intakes',p_year,'running') returning id into batch;
  -- s2180 T06: the job's typed outcomes are recorded once, only where the university's start date switch is live (as Admit now records them)
  typed_live:=exists(select from pipeline.typed_admission_switches s where s.provider_id=p_provider and s.field='intakes' and s.switched_on and s.mode='live');
  if typed_live then perform security.typed_job_record_v1(p_job); end if;
  -- s2180 T04: the periods two different pages of one course date differently inside this batch
  select coalesce(jsonb_object_agg(g.k,g.v),'{}'::jsonb) into disagree from (
    select x.course_id::text||'|'||lower(btrim(coalesce(x.intake_label,'')))||'|'||coalesce(x.campus_id::text,'all') k,
           jsonb_agg(distinct jsonb_build_object('evidence_id',x.evidence_id,'start_date',x.start_date)) v
      from jsonb_to_recordset(proof) x(evidence_id uuid,course_id uuid,campus_id uuid,start_date date,intake_label text,reason text)
      join pipeline.evidence_artifacts e on e.id=x.evidence_id
     where x.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') and x.course_id is not null and x.start_date is not null
       and not exists(select from catalogue.course_intakes w where w.course_id=x.course_id and w.status='withdrawn'  -- s2282: a date already withdrawn from this copy is no view
                        and w.start_date=x.start_date and w.evidence_id=x.evidence_id)
     group by 1 having count(distinct x.start_date)>1 and count(distinct e.source_url)>1) g;
  if cardinality(course_ids)>0 then
    fenced:=security.mdg_governed_begin_v1('d74:'||batch,course_ids,array['intakes'],null);
    perform security.mdg_present_v1(fenced);
    source:=security.coverage_sweep_source(p_provider);
  end if;
  for item in select r.*,security.admit_intake_held_v1(r.course_id,p_year,r.campus_id,r.intake_label,r.start_date) filled_after_fence  -- s1957 Engine-IntakePresenceByStart
  from jsonb_to_recordset(proof) as r(evidence_id uuid,row_number bigint,
    course_id uuid,campus_id uuid,start_date date,intake_label text,quote text,sha256 text,reason text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='FIELD_ALREADY_FILLED' and item.start_date is not null and not item.filled_after_fence
       and not security.admit_intake_calendar_row_v1(p_provider,p_year,item.start_date,item.quote) then disposition:='ROW_VERIFIED'; end if;  -- s1957: an additional intake
    if disposition='ROW_VERIFIED' and item.filled_after_fence then disposition:='FIELD_ALREADY_FILLED'; end if;
    if disposition='ROW_VERIFIED' and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;
    -- s1805 (COORD-20261208-426 item 6): judged again after the fence; the new dated row is inserted, then the same intake with the other date becomes inactive;
    -- if either step does not happen, both roll back (a live value is never removed without its replacement)
    if disposition='ROW_SUPERSEDES' then
      disposition:=coalesce(security.d74_intake_on_filled_v1(security.reader_rule_v1(p_provider,'intakes','on_filled',null)#>>'{}',item.course_id,p_year,
        item.intake_label,item.campus_id,item.start_date,true),'ROW_VERIFIED');
      if disposition in ('ROW_VERIFIED','ROW_SUPERSEDES') and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;
    end if;
    -- s2282 Intakes-BatchSameCopyHold (COORD-S1 release 438 §4): a start withdrawn from this very copy is not written from it again, as Admit now holds it
    -- (security.reader_job_admit_intakes_v1, withdrawn_from_this_copy). Only the same copy: a newer copy that proves the date may bring it back
    if disposition in ('ROW_VERIFIED','ROW_SUPERSEDES') and exists(select from catalogue.course_intakes w where w.course_id=item.course_id
         and w.status='withdrawn' and w.start_date=item.start_date and w.evidence_id=item.evidence_id) then
      disposition:='WITHDRAWN_FROM_THIS_COPY';
    end if;
    -- s2180 MAINT-06 (release 180 §1): a course another owner holds is not written by this batch; the row waits with the writer's own fence
    -- reason (security.d74_row_retry_due_v1 offers it again when the lease clears) and its siblings are written
    if disposition in ('ROW_VERIFIED','ROW_SUPERSEDES') and coalesce(fenced->'held','[]'::jsonb) @> jsonb_build_array(jsonb_build_object('course_id',item.course_id)) then
      disposition:='NATIVE_FENCE_OR_DUPLICATE';
    end if;
    -- s2180 T06 (release 184 §1): where the university's typed check for start dates is live, a date the reader did not prove to be a start is
    -- held, as Admit now holds it (security.typed_allows_v1); off or report mode changes nothing
    if typed_live and disposition in ('ROW_VERIFIED','ROW_SUPERSEDES') then
      if not security.typed_allows_v1(p_job,item.evidence_id,item.course_id,p_provider,'intakes',item.row_number::integer,item.start_date::text) then
        disposition:='TYPED_RECORD_HELD';
      end if;
    end if;
    -- s2180 T04 (release 183 §1): two different views of the course (stored copies of different pages, each a page of this course) that print
    -- different days for the same named period, year and campus: neither date is written, a start already live stays, and the period is held
    -- for a person in Layer 4 with both evidence ids. The same inside one batch and across runs. A newer copy of the same address is a refresh,
    -- and two differently named periods in one month are two periods: neither is a disagreement.
    if disposition in ('ROW_VERIFIED','ROW_SUPERSEDES') and item.course_id is not null and item.start_date is not null then
      views:=disagree->(item.course_id::text||'|'||lower(btrim(coalesce(item.intake_label,'')))||'|'||coalesce(item.campus_id::text,'all'));
      select jsonb_agg(distinct jsonb_build_object('evidence_id',i.evidence_id,'start_date',i.start_date,'live',true)) into live_views
        from catalogue.course_intakes i
        join pipeline.evidence_artifacts ev on ev.id=i.evidence_id
        join pipeline.evidence_artifacts cur on cur.id=item.evidence_id
       where i.course_id=item.course_id and i.intake_year=p_year and i.status='active' and i.campus_id is not distinct from item.campus_id
         and lower(btrim(i.intake_label))=lower(btrim(item.intake_label)) and i.start_date is not null and i.start_date<>item.start_date
         and ev.source_url is distinct from cur.source_url
         and (exists(select from pipeline.coverage_course_pages g where g.course_id=i.course_id and g.evidence_id=ev.id and g.status='bound')
              or exists(select from catalogue.course_links l where l.course_id=i.course_id and l.status='active' and l.link_type in ('official_course','official')
                          and security.d74_same_course_page_v1(p_provider,l.url,ev.source_url)));
      if views is not null or live_views is not null then
        views:=coalesce(views,jsonb_build_array(jsonb_build_object('evidence_id',item.evidence_id,'start_date',item.start_date)))||coalesce(live_views,'[]'::jsonb);
        disposition:='INTAKE_VIEWS_DISAGREE';
        if not exists(select from pipeline.layer4_review_items l
                       where l.entity_type='course' and l.entity_id=item.course_id and l.field_code='intakes' and l.status in ('pending','more_evidence')
                         and l.layer2_state->>'source'='d74_intake_views' and l.proposed_value->>'intake_year'=p_year::text
                         and l.proposed_value->>'intake_label'=lower(btrim(coalesce(item.intake_label,'')))
                         and l.proposed_value->>'campus_id' is not distinct from item.campus_id::text) then
          insert into pipeline.layer4_review_items(entity_type,entity_id,field_code,evidence_id,before_value,proposed_value,layer2_state,status,escalation_reason)
          values('course',item.course_id,'intakes',item.evidence_id,
            (select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'start_date',i.start_date,'evidence_id',i.evidence_id) order by i.id),'[]'::jsonb)
               from catalogue.course_intakes i where i.course_id=item.course_id and i.intake_year=p_year and i.status='active'
                and i.campus_id is not distinct from item.campus_id and lower(btrim(i.intake_label))=lower(btrim(item.intake_label))),
            jsonb_build_object('intake_year',p_year,'intake_label',lower(btrim(coalesce(item.intake_label,''))),'campus_id',item.campus_id,'views',views),
            jsonb_build_object('source','d74_intake_views','reason','INTAKE_VIEWS_DISAGREE','batch',batch,'reader_job_id',p_job,
              'evidence_ids',(select jsonb_agg(distinct v->'evidence_id') from jsonb_array_elements(views) v)),
            'pending',
            format('Two of this course''s own pages print different start dates for %s %s. Neither date is written; a start already live stays until a person decides which page is right.',
                   btrim(coalesce(item.intake_label,'')),p_year));
        end if;
      end if;
    end if;
    if disposition='ROW_SUPERSEDES' then
      begin
        row_id:=null;
        select coalesce(jsonb_agg(to_jsonb(i) order by i.id),'[]'::jsonb),array_agg(i.id order by i.id) into sup_before,sup_ids
          from catalogue.course_intakes i where i.course_id=item.course_id and i.status='active' and i.intake_year=p_year
            and i.campus_id is not distinct from item.campus_id and i.start_date is not null and i.start_date<>item.start_date
            and (lower(btrim(i.intake_label))=lower(btrim(item.intake_label)) or date_trunc('month',i.start_date)=date_trunc('month',item.start_date));
        insert into catalogue.course_intakes(course_id,intake_year,intake_label,start_date,campus_id,status,
          source_id,evidence_id,confidence,source_intake_key)
        values(item.course_id,p_year,item.intake_label,item.start_date,item.campus_id,'active',source,item.evidence_id,
          security.pipeline_num_v1('structured_intake.confidence_verified',0.9),
          'd74:'||item.start_date||':'||coalesce(item.campus_id::text,'all'))
        on conflict (course_id,source_id,source_intake_key) where source_id is not null and source_intake_key is not null
          do nothing returning id into row_id;
        if row_id is null then raise exception 's1805: the new intake was not stored (lock, fence or duplicate)'; end if;
        update catalogue.course_intakes i set status='inactive' where i.id=any(sup_ids) and i.status='active';
        get diagnostics sup_n=row_count;
        if coalesce(cardinality(sup_ids),0)=0 or sup_n<>cardinality(sup_ids) then raise exception 's1805: the live intake was not retired'; end if;
        insert into pipeline.field_supersessions(field,provider_id,course_id,batch_id,superseded_row_ids,new_row_id,mode,before,after_evidence_id,quote)
          values('intakes',p_provider,item.course_id,batch,sup_ids,row_id,'new_row',sup_before,item.evidence_id,item.quote);
        intended:=jsonb_build_object('course_id',item.course_id,'intake_year',p_year,'intake_label',item.intake_label,
          'start_date',item.start_date,'campus_id',item.campus_id,'status','active','source_id',source,'evidence_id',item.evidence_id);
        insert into pipeline.admin_control_events(area,action,target,detail)
          select 'intakes','pilot_write_v1',row_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
            'method','row_verified','table','catalogue.course_intakes','row_id',row_id,'provider_id',p_provider,
            'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,
            'write','supersede','quote',item.quote,'before',sup_before,'after',intended,
            'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
          from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
          returning id into strict event_id;
        admitted_courses:=array_append(admitted_courses,item.course_id);
        disposition:='ADMITTED';
      exception when others then
        event_id:=null; row_id:=null;
        disposition:='SUPERSEDE_ROLLED_BACK';
      end;
    end if;
    if disposition='ROW_VERIFIED' then
      begin
        insert into catalogue.course_intakes(course_id,intake_year,intake_label,start_date,campus_id,status,
          source_id,evidence_id,confidence,source_intake_key)
        values(item.course_id,p_year,item.intake_label,item.start_date,item.campus_id,'active',source,item.evidence_id,
          security.pipeline_num_v1('structured_intake.confidence_verified',0.9),
          'd74:'||item.start_date||':'||coalesce(item.campus_id::text,'all'))
        on conflict (course_id,source_id,source_intake_key) where source_id is not null and source_intake_key is not null
          do nothing returning id into row_id;
        if row_id is null then
          disposition:='NATIVE_FENCE_OR_DUPLICATE';
        else
          intended:=jsonb_build_object('course_id',item.course_id,'intake_year',p_year,'intake_label',item.intake_label,
            'start_date',item.start_date,'campus_id',item.campus_id,'status','active','source_id',source,'evidence_id',item.evidence_id);
          insert into pipeline.admin_control_events(area,action,target,detail)
            select 'intakes','pilot_write_v1',row_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
              'method','row_verified','table','catalogue.course_intakes','row_id',row_id,'provider_id',p_provider,
              'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,
              'write','insert','quote',item.quote,'after',intended,
              'calendar',(select security.d74_calendar_default_v1(p_provider,p_year,f)
                            from jsonb_array_elements(security.d74_calendar_intakes_v1(security.d74_active_mapping_v1(p_provider,'intakes'),p_year,'{}'::jsonb)) f
                           where f->>'date'=item.start_date::text and f->>'quote' is not distinct from item.quote limit 1),  -- s1767 (D80)
              'rule_b',(select x from (select security.d74_rule_b_v1(p_provider,p_year,k,item.intake_label,item.quote,item.start_date) x
                                        from unnest(array['session','month']) k) y where y.x ? 'reason' and y.x->>'reason' is null limit 1),  -- s1760
              'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
            from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
            returning id into strict event_id;
          admitted_courses:=array_append(admitted_courses,item.course_id);
          disposition:='ADMITTED';
        end if;
      exception when integrity_constraint_violation or no_data_found then
        event_id:=null;
        disposition:='NATIVE_ROW_REFUSED';
      end;
    end if;
    insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,receipt_id,proof_ok,proposed_value)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,
      item.reason in ('ROW_VERIFIED','ROW_SUPERSEDES','FIELD_ALREADY_FILLED'),jsonb_build_object('intake_year',p_year,'intake_label',item.intake_label,'campus_id',item.campus_id,'start_date',item.start_date,'status','active')
      ||jsonb_build_object('year_source',security.d74_year_source_evidence_v1(p_provider,'intakes',p_year,item.evidence_id,item.quote)));  -- s1801 (R5)
  end loop;
  if fenced is not null then perform security.mdg_governed_end_v1(fenced,'d74_intakes'); end if;
  if cardinality(admitted_courses)>0 then
    update pipeline.d74_field_batches b set publication=security.gdam_publish_v1(
      array(select distinct course from unnest(admitted_courses) course),'courses','intakes') where b.id=batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $function$;

insert into pipeline.admission_reason_catalogue (reason, stage, class, owner, explanation, retry_condition) values
  ('WITHDRAWN_FROM_THIS_COPY', 'decision', 'policy_hold', 'Layer 4 reviewer', 'This start was withdrawn, and the reading comes from the same stored copy it was withdrawn from; it is not written again from that copy.', 'a newer copy of the page proves the date, or the withdrawn start is restored')
on conflict (reason) do nothing;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure) is distinct from '2195261f924f097ee085229336923ff1' then
    raise exception 's2282 read-back: security.d74_intake_batch_v1 is not the definition of this change'; end if;
end $post$;
