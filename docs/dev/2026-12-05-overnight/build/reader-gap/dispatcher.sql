do $dispatch$
declare src text:=pg_get_functiondef('security.brain_governed_classes_v1(integer,text[])'::regprocedure);
 pair record;
begin
 for pair in select * from (values
  ($old$or (a.class_key='mapping_incomplete' and r.execution_mode='registered_service'$old$,
   $new$or (a.class_key='reader_gap' and a.version=2 and r.execution_mode='registered_service' and (
      (step.action_kind='reader_gap_queue' and r.target='security.brain_reader_gap_queue_v1(bigint)'::regprocedure and step.success_test='d73_coverage_page_pinned')
      or (step.action_kind='reader_gap_verify' and r.target='security.brain_reader_gap_verify_v1(bigint)'::regprocedure and step.success_test='d74_quote_value_receipt_valid')))
    or (a.class_key='mapping_incomplete' and r.execution_mode='registered_service'$new$),
  ($old$elsif item.class_key='page_moved' then$old$,
   $new$elsif item.class_key='reader_gap' then
     begin
      observation:=case item.action_kind when 'reader_gap_queue' then security.brain_reader_gap_queue_v1(item.gap_id)
       when 'reader_gap_verify' then security.brain_reader_gap_verify_v1(item.gap_id)
       else jsonb_build_object('status','failed','reason','UNREGISTERED_READER_ACTION') end;
     exception when others then
      observation:=jsonb_build_object('status','failed','reason','READER_GAP_EXECUTOR_ERROR','sqlstate',sqlstate,'detail',left(sqlerrm,300));
     end;
    elsif item.class_key='page_moved' then$new$),
  ($old$('mapping_incomplete','calendar_missing','page_moved') then coalesce(wait_since,now())$old$,
   $new$('mapping_incomplete','calendar_missing','page_moved','reader_gap') then coalesce(wait_since,now())$new$)
 ) x(prior,replacement) loop
  if (length(src)-length(replace(src,pair.prior,'')))/length(pair.prior)<>1 then raise exception 'Reader-gap dispatcher anchor changed'; end if;
  src:=replace(src,pair.prior,pair.replacement);
 end loop;
 execute src;
end $dispatch$;
