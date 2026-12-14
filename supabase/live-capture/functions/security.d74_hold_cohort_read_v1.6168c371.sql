CREATE OR REPLACE FUNCTION security.d74_hold_cohort_read_v1(p_gap bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with expected as (
    select b.id,b.provider_id,b.field,b.reporting_year from pipeline.gap_register g
    join pipeline.d74_field_batches b on b.id=case when pg_input_is_valid(g.evidence->>'batch_id','uuid')
      then (g.evidence->>'batch_id')::uuid end
    where g.id=p_gap and g.evidence->>'class_key'='hold_rate' and g.source_key='d74-hold-rate:'||b.id
      and b.provider_id=g.provider_id and b.field=g.module and b.state='stopped'
      and b.reporting_year::text=g.evidence->>'reporting_year'
  ), cohort as (
    select e.id,e.provider_id,e.field,e.reporting_year,d.receipt_id,d.course_id,d.evidence_id,d.sha256,d.quote,
      o.state,o.reason,o.validated_at
    from expected e join pipeline.d74_row_dispositions d on d.batch_id=e.id and d.receipt_id is not null
    left join lateral(select v.state,v.reason,v.validated_at from pipeline.pilot_write_outcomes v
      where v.receipt_event_id=d.receipt_id order by v.id desc limit 1) o on true
  ), assessment as (
    select c.id,c.provider_id,c.field,c.reporting_year,count(*) receipts,count(*) filter(where c.state='invalid') invalid,
      count(*) filter(where c.state='valid') valid,
      coalesce(jsonb_agg(jsonb_build_object('receipt_id',c.receipt_id,'course_id',c.course_id,
        'evidence_id',c.evidence_id,'sha256',c.sha256,'quote',c.quote,'state',c.state,'reason',c.reason,
        'validated_at',c.validated_at) order by c.receipt_id) filter(where c.state is distinct from 'valid'),'[]') held
    from cohort c group by c.id,c.provider_id,c.field,c.reporting_year
  )
  select coalesce((select jsonb_build_object('status',case when a.receipts=a.valid then 'solved' else 'failed' end,
    'reason',case when a.receipts=a.valid then 'COHORT_D57_VALID' else 'BATCH_D57_DISPOSITIONS_RECORDED' end,
    'batch_id',a.id,'provider_id',a.provider_id,'field',a.field,'reporting_year',a.reporting_year,
    'receipts',a.receipts,'valid',a.valid,'invalid',a.invalid,'held',a.held) from assessment a),
    jsonb_build_object('status','failed','reason','EXACT_STOPPED_BATCH_NOT_FOUND'))
$function$
