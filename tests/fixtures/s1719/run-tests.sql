-- Rollback fixtures exercise a calendar reader observation against its exact retained text.
do $cases$
declare q text:='Semester 1 starts on 22 February 2027'; p jsonb; r jsonb;
begin
 p:=jsonb_build_array(jsonb_build_object('period','Semester 1','date','2027-02-22','quote',q));
 r:=security.calendar_gap_periods_v1(q,p,2027);
 if r#>>'{periods,0,starts,0,date}' is distinct from '2027-02-22' then raise exception 'verbatim start refused %',r; end if;
 if security.calendar_gap_periods_v1(q,jsonb_set(p,'{0,date}','"2027-02-23"'),2027)->>'reason' is distinct from 'QUOTE_DATE_MISMATCH' then raise exception 'changed day accepted'; end if;
 if security.calendar_gap_periods_v1(replace(q,'starts','ends'),p,2027) ? 'periods' then raise exception 'invented start accepted'; end if;
 if security.calendar_gap_periods_v1(q,p||p,2027) ? 'periods' then raise exception 'conflicting period accepted'; end if;
 if security.calendar_gap_periods_v1(q,jsonb_set(p,'{0,campus}','"Overseas"'),2027) ? 'periods' then raise exception 'campus scope lost'; end if;
 if security.calendar_gap_periods_v1(q,p,2028) ? 'periods' then raise exception 'wrong edition accepted'; end if;
end $cases$;

-- An executor advances a retained source through the registered path without dispatching a paid reader.
do $cases$
declare j pipeline.calendar_gap_jobs; probe record; start_count int; 
begin
 if (select count(*) from pipeline.brain_playbook_steps where class_key='calendar_missing' and enabled)<>4 then raise exception 'four enabled calendar steps required'; end if;
 if security.brain_governed_classes_v1(1,array['fixture_no_such_class'])<>0 then raise exception 'class-scoped worker reached another playbook'; end if;
 if exists(select from pipeline.calendar_gap_jobs cj join pipeline.calendar_qualify_decisions d on d.provider_id=cj.provider_id and d.edition_year=cj.edition
   where security.calendar_gap_decision_v1(cj.provider_id,cj.edition) is not null) then raise exception 'opened an already approved edition'; end if;
 select cj.* into j from pipeline.calendar_gap_jobs cj where exists(select from security.calendar_gap_source_v1(cj.provider_id,cj.edition)) order by cj.gap_id limit 1;
 if j.gap_id is null then raise exception 'missing source-backed calendar fixture'; end if;

  update pipeline.brain_gap_progress set next_at=now()+interval '1 day' where class_key='calendar_missing' and gap_id<>j.gap_id;
  select count(*) into start_count from pipeline.recovery_actions where scope_key=j.gap_id::text;
  if security.brain_governed_classes_v1(1,array['calendar_missing'])<>1 then raise exception 'source step did not run'; end if;
  select action,result into probe from pipeline.recovery_actions where scope_key=j.gap_id::text order by id desc limit 1;
  if probe.action is distinct from 'calendar_official_source_lookup' or probe.result->>'outcome' is distinct from 'advance' then raise exception 'source did not advance %',probe; end if;
  if (select count(*) from pipeline.recovery_actions where scope_key=j.gap_id::text)<>start_count+1 then raise exception 'wrong action count'; end if;
end $cases$;
