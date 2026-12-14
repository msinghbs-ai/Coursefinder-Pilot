CREATE OR REPLACE FUNCTION security.d74_funnel_v1(p_year integer)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with batches as materialized (
    select b.id,b.provider_id,b.job_id,b.field from pipeline.d74_field_batches b where b.reporting_year=p_year
  ), retained as (
    select distinct b.provider_id,b.field,b.job_id,e.id evidence_id,e.content_hash
    from batches b join pipeline.reader_job_manifests m on m.job_id=b.job_id
    cross join lateral jsonb_array_elements(case when jsonb_typeof(m.items)='array' then m.items else '[]'::jsonb end) item
    join pipeline.evidence_artifacts e on e.id::text=item->>'evidence_id' and e.content_hash=item->>'sha256'
      and e.storage_path is not null
    where e.entity_id=b.provider_id or e.metadata->>'provider_id'=b.provider_id::text
      or exists(select from catalogue.courses c where c.id=e.entity_id and c.provider_id=b.provider_id)
  ), coverage as (
    select p.provider_id,p.field,count(distinct p.evidence_id) stored,
      count(distinct p.evidence_id) filter(where exists (select from pipeline.reader_job_item_results r
        where r.job_id=p.job_id and r.evidence_id=p.evidence_id and r.evidence_sha256=p.content_hash and r.status='ok')) read
    from retained p group by p.provider_id,p.field
  ), decisions as materialized (
    select b.provider_id,b.field,d.proof_ok,d.receipt_id,d.reason
    from batches b join pipeline.d74_row_dispositions d on d.batch_id=b.id
  ), rows as (
    select d.provider_id,d.field,count(*) filter(where d.proof_ok) rows_ok,
      count(d.receipt_id) admitted,count(*) filter(where d.reason='FIELD_ALREADY_FILLED') already_filled,
      count(*) filter(where outcome.state='valid') valid
    from decisions d left join lateral (select v.state from pipeline.pilot_write_outcomes v
      where v.receipt_event_id=d.receipt_id order by v.id desc limit 1) outcome on true
    group by d.provider_id,d.field
  ), holds as (
    select h.provider_id,h.field,jsonb_object_agg(h.reason,h.count) reasons from (
      select d.provider_id,d.field,d.reason,count(*) from decisions d where d.receipt_id is null
        and d.reason<>'FIELD_ALREADY_FILLED' group by d.provider_id,d.field,d.reason
    ) h group by h.provider_id,h.field
  )
  select coalesce(jsonb_agg(jsonb_build_object('provider_id',r.provider_id,'provider',p.display_name,'field',r.field,
    'pages_stored',coalesce(c.stored,0),'pages_read',coalesce(c.read,0),'rows_ok',r.rows_ok,'admitted',r.admitted,
    'already_filled',r.already_filled,'d57_valid',r.valid,'held_by_reason',coalesce(h.reasons,'{}'::jsonb))
    order by p.display_name,r.field),'[]'::jsonb)
  from rows r join catalogue.providers p on p.id=r.provider_id
  left join coverage c on (c.provider_id,c.field)=(r.provider_id,r.field)
  left join holds h on (h.provider_id,h.field)=(r.provider_id,r.field)
$function$
