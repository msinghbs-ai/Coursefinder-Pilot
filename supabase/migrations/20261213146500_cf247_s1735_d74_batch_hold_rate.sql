-- CF-247 s1735 (D74 D-6, COORD-20261207-311): limit the D57 stop to the affected batch and open its D68 hold-rate gap.
-- Replaces: blocking subsequent batches of an entire provider field because one earlier batch stopped.
-- Retires: none.

create function security.d74_open_hold_rate_v1() returns trigger
language plpgsql security definer set search_path='' as $fn$
declare
  written integer;
  invalid integer;
  opened_gap bigint;
  flag jsonb;
  evidence jsonb;
begin
  select count(d.receipt_id),count(*) filter(where o.state='invalid') into written,invalid
  from pipeline.d74_row_dispositions d
  left join lateral(select v.state from pipeline.pilot_write_outcomes v
    where v.receipt_event_id=d.receipt_id order by v.id desc limit 1) o on true
  where d.batch_id=new.id;
  if not security.d74_batch_must_stop_v1(written,invalid) then return new; end if;
  evidence:=jsonb_build_object('class_key','hold_rate','batch_id',new.id,'provider_id',new.provider_id,
    'reader_job_id',new.job_id,'field',new.field,'reporting_year',new.reporting_year,
    'receipts',written,'invalid',invalid);
  flag:=security.flag_raise_v1('provider',new.provider_id::text,new.provider_id,new.field,
    'd74_hold_rate_'||new.id,'Write-check invalid share crossed the limit in a single batch.',
    'hard','d74-batch-readback','auto',evidence,new.id::text,null);
  opened_gap:=security.engine_gap_open_v1('d68_roadblock','university',new.provider_id::text,new.provider_id,
    new.field,evidence||jsonb_build_object('flag_id',flag->'id'),'brain-detector','d74-hold-rate:'||new.id);
  insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version)
  select opened_gap,(flag->>'id')::bigint,p.class_key,p.version
  from pipeline.brain_playbooks p where p.class_key='hold_rate' and p.active
  on conflict(gap_id) do nothing;
  return new;
end $fn$;
revoke all on function security.d74_open_hold_rate_v1() from public,anon,authenticated,service_role;

create trigger d74_batch_open_hold_rate after update of state on pipeline.d74_field_batches
for each row when (new.state='stopped' and old.state is distinct from new.state)
execute function security.d74_open_hold_rate_v1();

create function security.d74_hold_cohort_read_v1(p_gap bigint) returns jsonb
language sql stable security definer set search_path='' as $fn$
  with expected as (
    select b.id,b.provider_id,b.field,b.reporting_year from pipeline.gap_register g
    join pipeline.d74_field_batches b on b.id=case when pg_input_is_valid(g.evidence->>'batch_id','uuid')
      then (g.evidence->>'batch_id')::uuid end
    where g.id=p_gap and g.evidence->>'class_key'='hold_rate' and g.source_key='d74-hold-rate:'||b.id
      and b.provider_id=g.provider_id and b.field=g.module and b.state='stopped'
      and b.reporting_year::text=g.evidence->>'reporting_year'
  ), cohort as (
    select e.id,e.provider_id,e.field,e.reporting_year,d.receipt_id,d.course_id,d.evidence_id,d.sha256,d.quote,
      o.state,o.reason,o.validated_at
    from expected e join pipeline.d74_row_dispositions d on d.batch_id=e.id and d.receipt_id is not null
    left join lateral(select v.state,v.reason,v.validated_at from pipeline.pilot_write_outcomes v
      where v.receipt_event_id=d.receipt_id order by v.id desc limit 1) o on true
  ), assessment as (
    select c.id,c.provider_id,c.field,c.reporting_year,count(*) receipts,count(*) filter(where c.state='invalid') invalid,
      count(*) filter(where c.state='valid') valid,
      coalesce(jsonb_agg(jsonb_build_object('receipt_id',c.receipt_id,'course_id',c.course_id,
        'evidence_id',c.evidence_id,'sha256',c.sha256,'quote',c.quote,'state',c.state,'reason',c.reason,
        'validated_at',c.validated_at) order by c.receipt_id) filter(where c.state is distinct from 'valid'),'[]') held
    from cohort c group by c.id,c.provider_id,c.field,c.reporting_year
  )
  select coalesce((select jsonb_build_object('status',case when a.receipts=a.valid then 'solved' else 'failed' end,
    'reason',case when a.receipts=a.valid then 'COHORT_D57_VALID' else 'BATCH_D57_DISPOSITIONS_RECORDED' end,
    'batch_id',a.id,'provider_id',a.provider_id,'field',a.field,'reporting_year',a.reporting_year,
    'receipts',a.receipts,'valid',a.valid,'invalid',a.invalid,'held',a.held) from assessment a),
    jsonb_build_object('status','failed','reason','EXACT_STOPPED_BATCH_NOT_FOUND'))
$fn$;
revoke all on function security.d74_hold_cohort_read_v1(bigint) from public,anon,authenticated,service_role;

update pipeline.brain_playbooks set active=false where class_key='hold_rate' and active;
insert into pipeline.brain_playbooks(class_key,version,active) values('hold_rate',2,true);
insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,success_test,max_attempts,enabled)
values('hold_rate',2,1,'hold_cohort_read','pipeline',0,'exact_d74_stopped_batch_read',1,true);
update pipeline.brain_action_routes set target='security.d74_hold_cohort_read_v1(bigint)'::regprocedure,
  execution_mode='registered_service',
  required_gate='Read the exact stopped batch, provider, field, year and D57 outcomes carried by its D-6 gap.'
where action_kind='hold_cohort_read' and toolset_key='pipeline';

do $scope$
declare
  name text;
  definition text;
  anchor text:=$old$b.state in ('awaiting_readback','stopped')$old$;
begin
  foreach name in array array['security.d74_intake_batch_v1(uuid,uuid,integer,integer)',
    'security.d74_fee_batch_v1(uuid,uuid,integer,integer)','security.d74_english_batch_v1(uuid,uuid,integer,integer)',
    'security.d74_intake_candidates_v1(integer,integer)','security.d74_field_candidates_v1(integer,integer)']
  loop
    definition:=pg_get_functiondef(name::regprocedure);
    if (length(definition)-length(replace(definition,anchor,'')))/length(anchor)<>1 then
      raise exception 's1735: D74 batch blocking predicate changed for %',name;
    end if;
    execute replace(definition,anchor,$new$b.state='awaiting_readback'$new$);
  end loop;
end $scope$;

do $worker$
declare
  d text:=pg_get_functiondef('security.brain_governed_classes_v1(integer,text[])'::regprocedure);
  routing text:=$old$              ('registration_row','exact_schedule_source_qualified'),('schedule_apply','qualified_schedule_applied'))))$old$;
  handler text:=$old$    elsif item.action_kind='observe_plan_gate' then$old$;
begin
  if (length(d)-length(replace(d,routing,'')))/length(routing)<>1
    or (length(d)-length(replace(d,handler,'')))/length(handler)<>1 then
    raise exception 's1735: class dispatcher no longer has the D-4 and D-6 route anchors';
  end if;
  d:=replace(d,routing,$new$              ('registration_row','exact_schedule_source_qualified'),('schedule_apply','qualified_schedule_applied')))
          or (a.class_key='hold_rate' and r.execution_mode='registered_service'
            and r.target='security.d74_hold_cohort_read_v1(bigint)'::regprocedure
            and (step.action_kind,step.success_test)=('hold_cohort_read','exact_d74_stopped_batch_read')))$new$);
  execute replace(d,handler,$new$    elsif item.action_kind='hold_cohort_read' then
      observation:=security.d74_hold_cohort_read_v1(item.gap_id);
$new$||handler);
end $worker$;
