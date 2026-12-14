CREATE OR REPLACE FUNCTION security.d74_course_monitor_recheck_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  batch record;
  route text;
  job uuid;
  answer jsonb;
  submitted integer:=0;
  reporting_year integer:=extract(year from now() at time zone 'Australia/Melbourne')::integer
    +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer;
  batch_limit integer:=least(security.pipeline_num_v1('d74.monitor_recheck_batch',32)::integer,
    security.pipeline_num_v1('cloudflare_reader.job_items_max',2000)::integer);
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-course-monitor-recheck')) then return jsonb_build_object('busy',true); end if;
  update pipeline.d74_course_monitor_changes c set state='held',reason='LINK_SCOPE_CHANGED',updated_at=now()
    from pipeline.evidence_artifacts e
    where e.id=c.evidence_id and c.state in ('pending_text','reading_text','reading_fields')
      and not exists(select from security.d74_course_monitor_scopes_v1() l where l.link_id=c.link_id
        and l.course_id=c.course_id and l.provider_id=c.provider_id and l.source_url=e.source_url);
  update pipeline.d74_course_monitor_changes c set state='held',
    reason=case when c.state='reading_text' then 'EXACT_TEXT_NOT_RETURNED' else 'FENCED_FIELDS_NOT_RETURNED' end,
    updated_at=now()
    from pipeline.reader_jobs j,pipeline.evidence_artifacts e
    where j.id=case when c.state='reading_text' then c.text_job else c.fields_job end
      and c.state in ('reading_text','reading_fields') and e.id=c.evidence_id
      and (j.state in ('refused','failed','done') or j.finished_at is not null)
      and not exists(select from pipeline.reader_job_item_results r join pipeline.reader_job_items i using(job_id,evidence_id,route)
        where r.job_id=j.id and r.evidence_id=c.evidence_id and r.evidence_sha256=e.content_hash and r.status='ok' and i.fenced
          and (c.state='reading_fields' and r.route='fields_v1' or c.state='reading_text' and r.route='page_text_v1'
            and nullif(btrim(r.output->>'text'),'') is not null));
  update pipeline.d74_course_monitor_changes c set
    state=case when t.code in ('university','university_college') then 'row_recheck_queued' else 'held' end,
    reason=case when t.code in ('university','university_college') then null else 'D74_UNIVERSITY_ROW_RECHECK_OUT_OF_SCOPE' end,
    updated_at=now()
    from pipeline.reader_jobs j,catalogue.providers p left join ref.provider_types t on t.id=p.provider_type_id
    where j.id=c.fields_job and p.id=c.provider_id and c.state='reading_fields' and j.state='done';

  for batch in
    with ready as (
      select c.provider_id,c.state,c.evidence_id,c.updated_at,
        row_number() over(partition by c.provider_id,c.state order by c.updated_at,c.evidence_id) pos
      from pipeline.d74_course_monitor_changes c
      where (c.state='pending_text' or c.state='reading_text'
        and exists(select from pipeline.reader_jobs j where j.id=c.text_job and j.state='done'))
    )
    select r.provider_id,r.state,array_agg(r.evidence_id order by r.pos) ids
    from ready r where r.pos<=batch_limit group by r.provider_id,r.state
    order by min(r.updated_at),r.provider_id,r.state limit 2 -- Fixed dispatcher bound on reader submissions per turn.
  loop
    route:=case when batch.state='pending_text' then 'page_text_v1' else 'fields_v1' end;
    answer:=public.svc_ondemand_submit_v1(batch.provider_id,route,batch.ids,'d74-course-monitor',null,reporting_year,
      'D74 exact changed official course page recheck');
    job:=(answer#>>'{jobs,0}')::uuid;
    if job is null then
      update pipeline.d74_course_monitor_changes set reason='READER_SUBMISSION_REFUSED',updated_at=now() where evidence_id=any(batch.ids);
      continue;
    end if;
    update pipeline.d74_course_monitor_changes set
      state=case when route='page_text_v1' then 'reading_text' else 'reading_fields' end,
      text_job=case when route='page_text_v1' then job else text_job end,
      fields_job=case when route='fields_v1' then job else fields_job end,
      reason=null,updated_at=now() where evidence_id=any(batch.ids);
    submitted:=submitted+1;
  end loop;
  return jsonb_build_object('submitted',submitted);
end $function$
