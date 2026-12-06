-- Version 1 describes D63 planning. Keep its history and shared planner route intact.
insert into pipeline.brain_action_routes(action_kind,toolset_key,target,execution_mode,required_gate) values
 ('reader_gap_queue','pipeline','security.brain_reader_gap_queue_v1(bigint)'::regprocedure,'registered_service','Exact scoped source, blank field and D73 independent sample gate'),
 ('reader_gap_verify','openrouter','security.brain_reader_gap_verify_v1(bigint)'::regprocedure,'registered_service','Native D73 fixed pin and reservation; independently valid exact D74 receipt');
insert into pipeline.brain_playbooks(class_key,version,active) values('reader_gap',2,true);
insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,success_test,max_attempts,enabled)
values ('reader_gap',2,1,'reader_gap_queue','pipeline',0,'d73_coverage_page_pinned',1,true),
 ('reader_gap',2,2,'reader_gap_verify','openrouter',security.pipeline_num_v1('ai_reader.call_cap_usd',0.02),'d74_quote_value_receipt_valid',1,true);

do $cadence$ declare current_cmd text; proposed text;
begin
 select call_sql into strict current_cmd from pipeline.rollup_targets where target_code='university-evidence-steps' and enabled for update;
 if strpos(current_cmd,$old$array['calendar_missing','mapping_incomplete','page_moved']$old$)=0 then raise exception 'University evidence target changed'; end if;
 proposed:=replace(current_cmd,$old$array['calendar_missing','mapping_incomplete','page_moved']$old$,$new$array['calendar_missing','mapping_incomplete','page_moved','reader_gap']$new$);
 update pipeline.rollup_targets set call_sql=proposed,call_md5=md5(proposed) where target_code='university-evidence-steps';
end $cadence$;
