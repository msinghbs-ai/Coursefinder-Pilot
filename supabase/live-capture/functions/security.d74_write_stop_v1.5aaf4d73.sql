CREATE OR REPLACE FUNCTION security.d74_write_stop_v1(p_provider uuid, p_field text, p_year integer)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with o as (
    select (select v.state from pipeline.pilot_write_outcomes v where v.receipt_event_id = d.receipt_id order by v.id desc limit 1) st
      from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id and d.receipt_id is not null
     where (b.reporting_year, b.field, b.provider_id) = (p_year, p_field, p_provider)
       and b.created_at >= now() - make_interval(hours => security.pipeline_num_v1('d74.write_stop_window_hours', 24)::integer))
  select case when security.d74_batch_must_stop_v1(count(*)::integer, (count(*) filter (where o.st = 'invalid'))::integer) then 'INVALID_SHARE_STOP' end from o
$function$
