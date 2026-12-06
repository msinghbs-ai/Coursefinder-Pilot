do $test$
declare
  work record;
  result jsonb;
  affected integer;
  total integer:=0;
  providers integer:=0;
  before_count bigint;
  une_artifact constant uuid:='e914e882-5bbe-4fd2-aec3-66197634d0f6';
  une_sha constant text:='c6d7a232639a7ec2103a9d84f22a2b1e2009528247e0b9a3bd4802bc452dc3e2';
begin
  if has_function_privilege('authenticated','public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)','execute')
    or not has_function_privilege('service_role','public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)','execute')
    or (select count(*) from pipeline.brain_playbook_steps s join pipeline.brain_playbooks p using(class_key,version)
      where p.class_key in ('fee_schedule_source_missing','fee_list_missing','fee_year_missing') and p.active and s.enabled)<>12 then
    raise exception 'D-4: schedule permissions or the four registered playbook actions were not installed';
  end if;
  perform security.brain_fee_schedule_cohort_v1();
  for work in
    select g.id,g.provider_id,(g.evidence->>'older_fees')::integer old_fees
    from pipeline.gap_register g join pipeline.brain_gap_progress p on p.gap_id=g.id and p.class_key='fee_schedule_source_missing'
    where g.opened_by='d74-fee-schedule-cohort' and g.evidence->>'registration_marker'='missing'
  loop
    result:=security.brain_fee_schedule_step_v1(work.id,'year_context_read');
    affected:=(result->>'course_holds')::integer;
    if result->>'reason' is distinct from 'FEE_SCHEDULE_REGISTRATION_MISSING' or affected is distinct from work.old_fees
      or exists(select from pipeline.brain_fee_schedule_work w where w.gap_id=work.id and w.request_id is not null) then
      raise exception 'D-4: missing registration did not create exact course holds without dispatch: %, %',work,result;
    end if;
    total:=total+affected;
    providers:=providers+1;
  end loop;
  if providers=0 or total=0 then raise exception 'D-4: no actual old-fee gap was exercised'; end if;
  if security.brain_fee_schedule_cohort_v1()<>0 then raise exception 'D-4: repeating the same input duplicated a gap'; end if;

  select count(*) into before_count from pipeline.admin_control_events e
    where e.action='pilot_write_v1' and e.detail->>'method'='schedule_verified';
  if exists(select from pipeline.evidence_artifacts e where e.id=une_artifact and e.content_hash=une_sha) then
    result:=public.svc_fee_schedule_apply_verified_v1('00003G',2027,'une_2027',une_artifact,une_sha,
      '2027 international annual tuition fees','[]');
    if result->>'reason' is distinct from 'EXACT_SCHEDULE_QUALIFICATION_MISSING'
      or result->>'applied'<>'0' then
      raise exception 'D-4: a generic source approval allowed an unqualified exact capture: %',result;
    end if;
  end if;
  if (select count(*) from pipeline.admin_control_events e
    where e.action='pilot_write_v1' and e.detail->>'method'='schedule_verified')<>before_count then
    raise exception 'D-4: held source created a write receipt';
  end if;
  raise exception 'CF-DBTEST-PASSED s1733 exact schedule guard and course-level typed holds: % providers, % courses',providers,total;
end $test$;
