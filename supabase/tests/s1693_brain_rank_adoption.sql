-- Rolled-back s1693 fixture. The signed E3 path is checked by the contract spec.
do $test$
declare
  v_class text := 's1693_fixture_'||gen_random_uuid();
  v_week timestamptz := date_trunc('week',now(),'Australia/Sydney')-interval '1 week';
  result jsonb;
begin
  insert into pipeline.brain_roadblock_classes(class_key,label,detector,scope_kind,escalation,lesson_reason_codes)
  values (v_class,'s1693 fixture','test','module','exhausted',array['evidenced_stall']);
  insert into pipeline.brain_playbooks(class_key,version,active) values (v_class,1,true);
  insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,success_test,max_attempts,enabled)
  values (v_class,1,1,'observe_1','pipeline',0,'check_1',2,true),
         (v_class,1,2,'observe_2','pipeline',0,'check_2',3,true),
         (v_class,1,3,'observe_3','pipeline',0,'check_3',4,false);
  insert into pipeline.brain_weekly_rankings(week_start,class_key,version,position,recommended_position,
    sample_count,solved_count,actual_usd,median_usd,median_ms,score)
  values (v_week,v_class,1,1,2,3,1,0,0,100,2),(v_week,v_class,1,2,1,3,3,0,0,100,8);
  begin
    perform security.brain_adopt_ranking_v1(v_class,1,v_week,'different_reason');
    raise exception 's1693: mismatched evidence was accepted';
  exception when raise_exception then
    if sqlerrm not like 'INVALID_INPUT:%' then raise; end if;
  end;
  result:=security.brain_adopt_ranking_v1(v_class,1,v_week,'evidenced_stall');
  if (result->>'version')::integer<>2 or (result->>'changed_positions')::integer<>2
     or (select version from pipeline.brain_playbooks where class_key=v_class and active) is distinct from 2
     or not exists (select from pipeline.brain_playbook_steps where class_key=v_class and version=1 and position=1 and action_kind='observe_1')
     or not exists (select from pipeline.brain_playbook_steps where class_key=v_class and version=2 and position=1 and action_kind='observe_2')
     or not exists (select from pipeline.brain_playbook_steps where class_key=v_class and version=2 and position=3 and not enabled)
     then raise exception 's1693: adoption changed the old version or copied the recommendation incorrectly'; end if;
  begin
    perform security.brain_adopt_ranking_v1(v_class,1,v_week,'evidenced_stall');
    raise exception 's1693: stale adoption was accepted';
  exception when raise_exception then
    if sqlerrm not like 'INVALID_INPUT:%' then raise; end if;
  end;
  if has_function_privilege('authenticated','security.brain_adopt_ranking_v1(text,integer,timestamptz,text)','execute') then
    raise exception 's1693: the private version publisher is executable by an authenticated caller';
  end if;
end $test$;
do $done$ begin raise exception 'CF-DBTEST-PASSED s1693 (evidence matching, version pinning, stale decision and grants)'; end $done$;
