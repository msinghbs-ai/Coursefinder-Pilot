CREATE OR REPLACE FUNCTION security.d74_batch_readback_v1(p_batch uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  batch pipeline.d74_field_batches;
  total integer;
  invalid integer;
  valid integer;
  state_after text;
begin
  select * into strict batch from pipeline.d74_field_batches b where b.id=p_batch for update;
  select count(*),count(*) filter(where o.state='invalid'),count(*) filter(where o.state='valid')
    into total,invalid,valid
  from pipeline.d74_row_dispositions d left join lateral (
    select state from pipeline.pilot_write_outcomes v where v.receipt_event_id=d.receipt_id order by v.id desc limit 1
  ) o on true where d.batch_id=p_batch and d.receipt_id is not null;
  state_after:=case when batch.state='stopped' or security.d74_batch_must_stop_v1(total,invalid) then 'stopped'
    when total=invalid+valid then 'done' else 'awaiting_readback' end;
  update pipeline.d74_field_batches b set state=state_after,completed_at=case when state_after in ('done','stopped')
    then coalesce(b.completed_at,now()) end where b.id=p_batch;
  return jsonb_build_object('batch',p_batch,'state',state_after,'written',total,'valid',valid,'invalid',invalid);
end $function$
