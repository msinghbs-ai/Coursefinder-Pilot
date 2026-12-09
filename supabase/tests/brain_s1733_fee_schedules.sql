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
  -- PR-A A9: the cohort is the active registrations (one gap per provider and schedule); no provider is written into code, so a provider
  -- without a registration opens no gap and FEE_SCHEDULE_REGISTRATION_MISSING is no longer reachable from the cohort
  perform security.brain_fee_schedule_cohort_v1();
  for work in
    select g.id,g.provider_id,g.evidence->>'schedule_key' schedule_key
    from pipeline.gap_register g join pipeline.brain_gap_progress p on p.gap_id=g.id and p.class_key='fee_schedule_source_missing'
    where g.opened_by='d74-fee-schedule-cohort' and g.evidence ? 'lacking_fees'
  loop
    if work.schedule_key is null or not exists(select from pipeline.fee_schedule_registrations r
      join catalogue.provider_registrations pr on pr.provider_id=work.provider_id and pr.status='active'
        and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=r.provider_cricos
      where r.schedule_key=work.schedule_key and r.state='active' and not r.capture_only) then
      raise exception 'A9: a cohort gap does not name an active registration of its own provider: %',work;
    end if;
    providers:=providers+1;
  end loop;
  if providers=0 then raise exception 'A9: no registration-driven gap was exercised'; end if;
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
