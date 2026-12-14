CREATE OR REPLACE FUNCTION security.d74_enqueue_official_link_recheck_v1(p_link uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  queued integer;
begin
  insert into pipeline.d74_official_link_rechecks
    (source_batch_id,provider_id,course_id,field,reporting_year,job_id,evidence_id,source_url,row_number,official_link_id,link_revision)
  select distinct on (b.job_id,b.field,b.reporting_year,d.evidence_id,d.row_number)
    b.id,b.provider_id,c.id,b.field,b.reporting_year,b.job_id,e.id,e.source_url,d.row_number,l.id,
    security.d74_official_link_revision_v1(l.id,l.evidence_id)
  from catalogue.course_links l
  join catalogue.courses c on c.id=l.course_id and c.lifecycle_status='active'
  join pipeline.evidence_artifacts e on e.source_url=l.url and e.storage_path is not null and e.content_hash~'^[0-9a-f]{64}$'
  join pipeline.d74_row_dispositions d on d.evidence_id=e.id and d.reason='OFFICIAL_COURSE_BINDING_MISSING'
    and (d.course_id is null or d.course_id=c.id)
  join pipeline.d74_field_batches b on b.id=d.batch_id and b.provider_id=c.provider_id
  join pipeline.reader_jobs j on j.id=b.job_id and j.state='done' and j.route='fields_v1'
  where l.id=p_link and l.status='active' and l.link_type in ('official_course','official')
    and security.provider_page_host_v1(c.provider_id,l.url)='own'
    and coalesce(j.finished_at,j.created_at)>=now()-make_interval(days=>security.pipeline_num_v1('d74.intake_lookback_days',7)::integer)
    and (d.course_id=c.id or exists(select from pipeline.evidence_artifacts link_evidence
      where link_evidence.id=l.evidence_id and link_evidence.source_url=e.source_url
        and link_evidence.storage_path is not null and link_evidence.content_hash=e.content_hash))
    and not exists(select from pipeline.d74_official_link_rechecks prior
      where (prior.job_id,prior.field,prior.reporting_year,prior.evidence_id,prior.row_number,prior.link_revision)=
        (b.job_id,b.field,b.reporting_year,d.evidence_id,d.row_number,security.d74_official_link_revision_v1(l.id,l.evidence_id)))
  order by b.job_id,b.field,b.reporting_year,d.evidence_id,d.row_number,b.created_at desc,b.id
  on conflict do nothing;
  get diagnostics queued=row_count;
  return queued;
end $function$
