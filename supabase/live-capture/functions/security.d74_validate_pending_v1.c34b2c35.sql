CREATE OR REPLACE FUNCTION security.d74_validate_pending_v1(p_batch uuid, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  batch pipeline.d74_field_batches;
  qualified text;
  receipt bigint;
begin
  select * into strict batch from pipeline.d74_field_batches b where b.id=p_batch for update;
  update pipeline.d74_field_batches b set last_readback_at=now() where b.id=p_batch;
  if batch.state<>'awaiting_readback' then return security.d74_batch_readback_v1(p_batch); end if;
  select q.validator_md5 into qualified from pipeline.pilot_write_validator_qualifications q
    where q.verdict='pass' order by q.id desc limit 1;
  if qualified is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('batch',p_batch,'state','awaiting_readback','reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for receipt in
    select d.receipt_id from pipeline.d74_row_dispositions d
    left join lateral (select v.state,v.reason,v.validated_at from pipeline.pilot_write_outcomes v
      where v.receipt_event_id=d.receipt_id order by v.id desc limit 1) o on true
    where d.batch_id=p_batch and d.receipt_id is not null
      and (o.state is null or o.state='cannot_validate' and o.reason in ('consumer_not_showing','refresh_not_acknowledged')
        and (exists(select from pipeline.refresh_revisions r where r.course_id=d.course_id and r.state='acknowledged'
          and r.acknowledged_at>o.validated_at)
          -- s1832 (COORD-20261208-452 item 2): or the wait has passed, when the acknowledgement came before the check, up to the retry limit
          or (o.validated_at < now() - make_interval(mins => security.pipeline_num_v1('readback.consumer_retry_minutes', 10)::integer)
              and (select count(*) from pipeline.pilot_write_outcomes v2 where v2.receipt_event_id=d.receipt_id)
                  < security.pipeline_num_v1('readback.consumer_retry_max', 6)::integer)))
    order by o.validated_at nulls first,d.receipt_id
    limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('validator.consumer_readbacks_per_run',40)::integer))
  loop
    perform security.pilot_write_validate_v1(receipt,0,true);
  end loop;
  return security.d74_batch_readback_v1(p_batch);
end $function$
