-- Each previously affected run goes through the deployed dispatch entry point within rollback.
do $cases$ declare u record; a jsonb; z jsonb; seen int:=0;
begin
 for u in select id,provider_id,stage_seq,stage_state,report from pipeline.university_runs
  where ended_at is null and report#>>'{held,stage}'='validate' and report#>>'{held,reason}'='STAGE_ERROR: invalid input syntax for type json'
  and next_at is not null order by id loop
   a:=security.workflow_advance_v1(u.id);
   if a#>>'{answer,status}' is distinct from 'done' then raise exception 'Validate did not advance %: %',u.id,a; end if;
   select (detail->>'answer')::jsonb into strict z from pipeline.university_run_steps where run_id=u.id and step='validate' order by id desc limit 1;
   if z->>'cycle' is distinct from u.stage_state->>'cycle' or z->'c23' is distinct from (select report->'c23' from pipeline.mdg_cycles where id=(u.stage_state->>'cycle')::uuid) then raise exception 'C23 receipt differs %',u.id; end if;
   update pipeline.mdg_cycles set report=jsonb_set(report,'{c23,passed}','false') where id=(u.stage_state->>'cycle')::uuid;
   if security.workflow_stage_v1(u.id,'validate','{}')->>'reason' is distinct from 'C23_RECEIPT_NOT_PASSED' then raise exception 'Failed C23 receipt permitted'; end if;
   update pipeline.university_runs set next_at=null,report=jsonb_set(report,'{held}',jsonb_build_object('stage','validate','at',now()-interval '11 minutes','reason','STAGE_ERROR: rollback fixture')) where id=u.id;
   perform security.workflow_stage_error_watch_v1();
   perform security.workflow_stage_error_watch_v1();
   if (select count(*) from pipeline.brain_gap_progress b join pipeline.gap_register g on g.id=b.gap_id join pipeline.enrichment_flags f on f.id=b.flag_id
      where g.evidence->>'run_id'=u.id::text and g.evidence#>>'{held,reason}'='STAGE_ERROR: rollback fixture' and f.kind='hard' and b.class_key='stall')<>1 then raise exception 'Stage error did not open one roadblock'; end if;
   seen:=seen+1;
 end loop;
 if seen=0 then raise exception 'No affected run exercised'; end if;
end $cases$;
