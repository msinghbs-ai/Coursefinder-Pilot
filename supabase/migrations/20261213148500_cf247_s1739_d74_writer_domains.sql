-- CF-247 s1739 (D74 D-10): assign field ownership and retire the replaced legacy writer in the same change.
-- Replaces: overlapping fee writer locks and the still-scheduled MDG daily cycle, already switched off by s1680.
-- Retires: the MDG daily cycle cron firing and the exact superseded D22 routes documented below. Existing jobs and data are retained.

create table pipeline.d74_writer_domains (
  field text primary key,
  owning_route text not null,
  scope text not null,
  executors regprocedure[] not null check(cardinality(executors)>0),
  introduced_in text not null
);
comment on table pipeline.d74_writer_domains is 'One governed owner per D74 field, with the exact native write entry points for each of its supported evidence routes.';
alter table pipeline.d74_writer_domains enable row level security;
revoke all on pipeline.d74_writer_domains from public,anon,authenticated,service_role;

insert into pipeline.d74_writer_domains(field,owning_route,scope,executors,introduced_in) values
 ('fees','D74 international tuition','Australian 2027 international course-page and registered C77 schedule evidence',
  array['security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure,
        'public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure,
        'public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure],'s1739'),
 ('intakes','D74 course intakes','Official international course evidence and Rule B calendar proof where needed',
  array['security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure],'s1739'),
 ('english','D74 course-level English','Official university course evidence for course-level IELTS. C91 provider-level policy has its own governed scope.',
  array['security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure],'s1739'),
 ('entry','Native academic entry','Governed academic-entry matrix evidence. D74 hands off requests and links the native plan.',
  array['security.gdam_entry_matrix_admit_v1(uuid,jsonb)'::regprocedure],'s1739'),
 ('scholarships','Native scholarships','Governed scholarship evidence and applicability. D74 hands off requests and links the native plan.',
  array['security.gdam_scholarship_admit_v1(uuid,jsonb)'::regprocedure],'s1739'),
 ('description','Native course descriptions','Native description proof and admission decisions. D74 hands off requests and links the native plan.',
  array['security.course_description_machine_admit_v1(uuid,text)'::regprocedure],'s1739');

create function security.course_fee_writer_key_v1(p_provider uuid) returns bigint
language sql immutable strict set search_path='' as $fn$
  select hashtextextended('current-course-tuition:'||p_provider,0)
$fn$;
revoke all on function security.course_fee_writer_key_v1(uuid) from public,anon,authenticated,service_role;

do $fee_scope$
declare
  d text;
  anchor text;
  replacement text;
  route record;
begin
  for route in select * from (values
    ('security.d74_fee_batch_v1(uuid,uuid,integer,integer)',
      'pg_try_advisory_xact_lock(hashtext(''d74-fees:''||p_provider))',
      'pg_try_advisory_xact_lock(security.course_fee_writer_key_v1(p_provider))'),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)',
      'perform pg_advisory_xact_lock(hashtextextended(''d74-fee-schedule:''||fee_source.provider_id,0));',
      'perform pg_advisory_xact_lock(security.course_fee_writer_key_v1(fee_source.provider_id));'),
    ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)',
      'if v_source is null then raise exception ''no qualified fee schedule source for provider %'', p_provider_cricos; end if;',
      'if v_source is null then raise exception ''no qualified fee schedule source for provider %'', p_provider_cricos; end if;'
       ||chr(10)||'  perform pg_advisory_xact_lock(security.course_fee_writer_key_v1(v_provider));')
  ) v(signature,current_anchor,new_code)
  loop
    d:=pg_get_functiondef(route.signature::regprocedure);
    anchor:=route.current_anchor;
    replacement:=route.new_code;
    if (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
      raise exception 's1739: expected one exact fee scope anchor in %',route.signature;
    end if;
    execute replace(d,anchor,replacement);
  end loop;
end $fee_scope$;

create temporary table s1739_replaced_routes(name text primary key,replacement text not null) on commit drop;
insert into s1739_replaced_routes(name,replacement) values
 ('mdg-daily-cycle','workflow-dispatch'),
 ('fee-reader','d74-verified-fees-english'),
 ('fee-period-settle','d74-verified-fees-english'),
 ('provider-fee-profiles-apply','d74-fee-schedules'),
 ('intake-dates-apply','d74-verified-intakes'),
 ('provider-calendar-defaults','d74-verified-intakes (Rule B)'),
 ('coverage-admit-intakes','d74-verified-intakes');

do $retire$
declare
  target record;
  before_state jsonb;
  after_state jsonb;
  retention integer:=security.pipeline_num_v1('hygiene.retire_after_days',14)::integer;
  finished integer;
begin
  select count(distinct r.provider_id) into finished from pipeline.university_runs r where r.state='done';
  if security.pipeline_num_v1('mdg.daily_cycle_on',0)<>0
    or finished<security.pipeline_num_v1('workflow.retire_daily_cycle_after_universities',2)
    or not exists(select from pipeline.rollup_targets r where r.target_code='workflow-dispatch' and r.enabled and r.mode='live')
    or exists(select from pipeline.mdg_cycles c where c.requested_by='mdg-daily-cycle' and c.state in ('reading','admitted')) then
    raise exception 's1739: replacement workflow or legacy daily cycle is not ready for retirement';
  end if;
  if exists(select from s1739_replaced_routes x where not exists(select from pipeline.component_register c
    where c.kind='job' and c.name=x.name and c.status in ('retiring','retired'))) then
    raise exception 's1739: replaced job has no established retirement in the component register';
  end if;
  if exists(select from cron.job j where j.jobname='mdg-daily-cycle'
    and j.command is distinct from 'select security.mdg_daily_cycle_tick_v1();') then
    raise exception 's1739: daily cycle schedule points at a different executor';
  end if;

  select jsonb_agg(jsonb_build_object('job',x.name,'replacement',x.replacement,'cron_active',j.active,
    'status',c.status,'retire_after',c.retire_after) order by x.name) into before_state
  from s1739_replaced_routes x left join cron.job j on j.jobname=x.name
  join pipeline.component_register c on c.kind='job' and c.name=x.name;

  for target in select j.jobid from cron.job j join s1739_replaced_routes x on x.name=j.jobname where j.active loop
    perform cron.alter_job(target.jobid,active=>false);
  end loop;
  update pipeline.maintenance_job_snapshot m set restore_blocked='D74 D-10: replaced field writer. Restore its owning route instead.'
    from s1739_replaced_routes x where m.kind='job' and m.name=x.name and m.restored_at is null and m.restore_blocked is null;
  update pipeline.field_execution_registry f set enabled=false,updated_at=now()
    where f.enabled and exists(select from s1739_replaced_routes x where x.name in (f.lane_code,f.legacy_job));
  update pipeline.admission_rules a set enabled=false,updated_at=now()
    where a.enabled and exists(select from s1739_replaced_routes x where x.name in (a.rule_code,a.legacy_job));
  update pipeline.rollup_targets r set enabled=false,updated_at=now()
    where r.enabled and exists(select from s1739_replaced_routes x where x.name in (r.target_code,r.legacy_job));
  update pipeline.component_register c set replaced_by=x.replacement,
    retire_after=coalesce(c.retire_after,current_date+retention),
    note=left(concat_ws(' | ',c.note,'D74 D-10 confirms the exact replacement and blocks maintenance restore.'),2000),
    updated_at=now()
  from s1739_replaced_routes x where c.kind='job' and c.name=x.name;

  select jsonb_agg(jsonb_build_object('job',x.name,'replacement',x.replacement,'cron_active',j.active,
    'status',c.status,'retire_after',c.retire_after) order by x.name) into after_state
  from s1739_replaced_routes x left join cron.job j on j.jobname=x.name
  join pipeline.component_register c on c.kind='job' and c.name=x.name;
  insert into pipeline.admin_control_events(area,action,target,detail)
  values('maintenance','d74_writer_domain_cutover','pipeline',
    jsonb_build_object('release','s1739','workflow_providers_done',finished,'before',before_state,'after',after_state));
end $retire$;
