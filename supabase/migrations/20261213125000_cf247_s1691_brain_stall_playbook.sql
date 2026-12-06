-- CF-247 s1691, D68. Versioned roadblock catalog and the E2 dispatcher-stall playbook.
-- Replaces: nothing.
-- Retires: nothing.

create table pipeline.brain_roadblock_classes (
  class_key text primary key,
  label text not null,
  detector text not null,
  scope_kind text not null check (scope_kind in ('country','provider','module')),
  escalation text not null check (escalation in ('exhausted','next_window'))
);
comment on table pipeline.brain_roadblock_classes is 'D68: supported roadblock classes, their source of evidence, scope and escalation rule.';

create table pipeline.brain_playbooks (
  class_key text not null references pipeline.brain_roadblock_classes(class_key),
  version integer not null check (version > 0),
  active boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (class_key,version)
);
create unique index brain_playbooks_active_idx on pipeline.brain_playbooks(class_key) where active;
comment on table pipeline.brain_playbooks is 'D68: playbook versions. An open gap keeps the version with which it started.';

create table pipeline.brain_playbook_steps (
  class_key text not null,
  version integer not null,
  position integer not null check (position > 0),
  action_kind text not null,
  toolset_key text not null references pipeline.platform_toolsets(key),
  estimated_usd numeric not null check (estimated_usd >= 0),
  success_test text not null,
  max_attempts integer not null check (max_attempts > 0),
  enabled boolean not null default true,
  primary key (class_key,version,position),
  foreign key (class_key,version) references pipeline.brain_playbooks(class_key,version)
);
comment on table pipeline.brain_playbook_steps is 'D68: ordered, version-pinned registered actions and success tests.';

create table pipeline.brain_gap_progress (
  gap_id bigint primary key references pipeline.gap_register(id),
  flag_id bigint not null references pipeline.enrichment_flags(id),
  class_key text not null,
  version integer not null,
  state text not null default 'queued' check (state in ('queued','solved','exception')),
  next_at timestamptz not null default now(),
  opened_at timestamptz not null default now(),
  finished_at timestamptz,
  foreign key (class_key,version) references pipeline.brain_playbooks(class_key,version)
);
create index brain_gap_progress_due_idx on pipeline.brain_gap_progress(next_at,gap_id) where state='queued';
comment on table pipeline.brain_gap_progress is 'D68: one playbook cursor per E3b gap, retaining the detector flag without changing the gap or the flag.';

create table pipeline.brain_hourly_digest (
  hour timestamptz primary key,
  opened integer not null,
  solved integer not null,
  exceptions integer not null,
  actual_usd numeric not null,
  observed_at timestamptz not null
);
comment on table pipeline.brain_hourly_digest is 'D68: per-hour snapshot for operational status and the Admin. Amounts are settled playbook cost.';

revoke all on pipeline.brain_roadblock_classes,pipeline.brain_playbooks,pipeline.brain_playbook_steps,
  pipeline.brain_gap_progress,pipeline.brain_hourly_digest from public,anon,authenticated,service_role;

insert into pipeline.brain_roadblock_classes(class_key,label,detector,scope_kind,escalation) values
  ('bad_crawl_root','Bad crawl root','crawl root validation','provider','exhausted'),
  ('page_moved','Page missing or moved','stored HTTP status and redirect','provider','exhausted'),
  ('challenge_page','Challenge page','classified source read','provider','exhausted'),
  ('fee_year_missing','Fee year missing','typed year-context hold','module','exhausted'),
  ('pdf_schedule','PDF schedule requires registration','schedule evidence classification','module','exhausted'),
  ('missing_website','Missing official website','D67 website discovery','provider','exhausted'),
  ('reader_gap','Reader gap','typed reader hold or module canary','module','exhausted'),
  ('spend_cap_reached','Spend cap reached','registered usage guard','module','next_window'),
  ('stall','Workflow or scheduler stalled','E2 reconciler flag','module','exhausted'),
  ('identity_ambiguity','Identity ambiguity','course or provider identity hold','provider','exhausted'),
  ('hold_rate','High hold rate','E3 scoped cohort','module','exhausted');

insert into pipeline.brain_playbooks(class_key,version,active) values ('stall',1,true);
insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,success_test,max_attempts)
values ('stall',1,1,'observe_dispatcher','pipeline',0,'dispatch_progress',2);

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values
  ('pipeline','brain.batch_size','Roadblocks per firing','Maximum intake and work items per firing.','number','20',1,200,'items',3540,'Job sizes','security.brain_tick_v1','D68'),
  ('pipeline','brain.stall_retry_minutes','Minutes before observing a stall again','Allows the existing dispatcher a chance to make progress before an exception.','number','30',5,1440,'minutes',3541,'Job sizes','security.brain_tick_v1','D68'),
  ('pipeline','brain.admin_page_size','Roadblock Admin page limit','Maximum items returned by each bounded Admin list.','number','50',1,200,'items',3542,'Job sizes','security.brain_admin_read_v1','D68');

insert into pipeline.recovery_rules(rule_key,symptom,detect,action_kind,action,max_attempts,reason)
values ('brain_stall_observe','e2_stall','{"source":"gap_register","kind":"recovery_exhausted"}',
  're_step','{"handler":"security.brain_tick_v1","observation_only":true}',2,'D68 observations use the existing E2 recovery action ledger');

create unique index brain_recovery_attempt_idx
on pipeline.recovery_actions(scope_key,(result->>'position'),(result->>'attempt'))
where rule_key='brain_stall_observe';

create function security.brain_dispatch_progress_v1(p_flag bigint) returns boolean
language sql stable security definer set search_path='' as $fn$
  select coalesce((
    select case f.entity
      when 'job' then exists (
        select from pipeline.rollup_targets t where t.target_code=f.entity_key
          and t.last_status='succeeded' and t.last_finished_at > f.flagged_at
      )
      when 'workflow_run' then exists (
        select from pipeline.university_runs u
        where u.id=case when f.entity_key ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then f.entity_key::uuid end
          and (u.state='done' and u.ended_at > f.flagged_at
            or u.state not in ('done','failed','refused') and exists (
              select from pipeline.university_run_steps s
              where s.run_id=u.id and s.at > f.flagged_at and s.detail->>'status'='done'
            ))
      )
      else false end
    from pipeline.enrichment_flags f where f.id=p_flag
  ),false)
$fn$;
revoke all on function security.brain_dispatch_progress_v1(bigint) from public,anon,authenticated,service_role;

create function security.brain_tick_v1() returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  work record;
  batch_size integer := security.pipeline_num_v1('brain.batch_size',20)::integer;
  retry_minutes integer := security.pipeline_num_v1('brain.stall_retry_minutes',30)::integer;
  bucket timestamptz := date_trunc('hour',now(),'UTC');
  started timestamptz;
  elapsed_ms bigint;
  opened_count integer;
  checked_count integer := 0;
  next_attempt integer;
  outcome text;
begin
  if not pg_try_advisory_xact_lock(hashtext('security.brain_tick_v1')) then
    return jsonb_build_object('busy',true);
  end if;

  insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version)
  select g.id,f.id,p.class_key,p.version
  from pipeline.gap_register g
  join pipeline.enrichment_flags f on f.id=case when g.source_key ~ '^[0-9]{1,18}$' then g.source_key::bigint end
  join pipeline.brain_playbooks p on p.class_key='stall' and p.active
  where g.gap_kind='recovery_exhausted' and g.opened_by='enrichment-flag' and g.state='open'
    and f.source='reconciler' and f.state='raised'
    and f.reason_code in ('job_overdue','workflow_run_overdue','workflow_stage_too_old')
    and not exists (select from pipeline.brain_gap_progress a where a.gap_id=g.id)
  order by g.opened_at,g.id limit batch_size
  on conflict (gap_id) do nothing;
  get diagnostics opened_count = row_count;

  for work in
    select a.gap_id,a.flag_id,s.position,s.action_kind,s.max_attempts
    from pipeline.brain_gap_progress a
    cross join lateral (
      select step.position,step.action_kind,step.max_attempts
      from pipeline.brain_playbook_steps step
      where (step.class_key,step.version)=(a.class_key,a.version) and step.enabled
        and (step.action_kind,step.success_test)=('observe_dispatcher','dispatch_progress')
      order by step.position limit 1
    ) s
    where a.state='queued' and a.next_at<=now()
    order by a.next_at,a.gap_id limit batch_size for update of a skip locked
  loop
    started := clock_timestamp();
    select count(*)+1 into next_attempt from pipeline.recovery_actions e
    where e.rule_key='brain_stall_observe' and e.scope_key=work.gap_id::text and e.result->>'position'=work.position::text;

    outcome := case when security.brain_dispatch_progress_v1(work.flag_id) then 'solved'
      when next_attempt>=work.max_attempts then 'exception' else 'retry' end;
    elapsed_ms := round(extract(epoch from clock_timestamp()-started)*1000)::bigint;

    insert into pipeline.recovery_actions(rule_key,scope_key,action,result)
    values ('brain_stall_observe',work.gap_id::text,work.action_kind,
      jsonb_build_object('gap_id',work.gap_id,'flag_id',work.flag_id,'position',work.position,
        'attempt',next_attempt,'actual_usd',0,'elapsed_ms',elapsed_ms,'outcome',outcome));

    update pipeline.brain_gap_progress
    set state=case when outcome='retry' then 'queued' else outcome end,
        next_at=now()+make_interval(mins=>retry_minutes),
        finished_at=case when outcome<>'retry' then now() end
    where gap_id=work.gap_id;
    checked_count := checked_count+1;
  end loop;

  insert into pipeline.brain_hourly_digest(hour,opened,solved,exceptions,actual_usd,observed_at)
  values (bucket,
    (select count(*) from pipeline.brain_gap_progress where opened_at>=bucket),
    (select count(*) from pipeline.brain_gap_progress where state='solved' and finished_at>=bucket),
    (select count(*) from pipeline.brain_gap_progress where state='exception' and finished_at>=bucket),
    (select coalesce(sum((result->>'actual_usd')::numeric),0) from pipeline.recovery_actions
       where rule_key='brain_stall_observe' and at>=bucket),now())
  on conflict (hour) do update set opened=excluded.opened,solved=excluded.solved,
    exceptions=excluded.exceptions,actual_usd=excluded.actual_usd,observed_at=excluded.observed_at;
  return jsonb_build_object('opened',opened_count,'checked',checked_count,'hour',bucket);
end $fn$;
revoke all on function security.brain_tick_v1() from public,anon,authenticated,service_role;

create function security.brain_admin_read_v1(p_view text) returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare page_size integer := security.pipeline_num_v1('brain.admin_page_size',50)::integer;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(),0)<6 then
    raise exception 'Signed Platform Admin required' using errcode='42501';
  end if;
  if p_view='overview' then
    return jsonb_build_object(
      'classes',(select count(*) from pipeline.brain_roadblock_classes),
      'active_playbooks',(select count(*) from pipeline.brain_playbooks where active),
      'queued',(select count(*) from pipeline.brain_gap_progress where state='queued'),
      'solved',(select count(*) from pipeline.brain_gap_progress where state='solved'),
      'exceptions',(select count(*) from pipeline.brain_gap_progress where state='exception'));
  elsif p_view in ('roadblocks','exceptions') then
    return (select coalesce(jsonb_agg(to_jsonb(x) order by x.opened_at desc,x.gap_id desc),'[]')
      from (
        select p.*,g.scope_kind,g.scope_key,g.provider_id,g.module,f.reason_code
        from pipeline.brain_gap_progress p join pipeline.gap_register g on g.id=p.gap_id
        join pipeline.enrichment_flags f on f.id=p.flag_id
        where p_view='roadblocks' or p.state='exception'
        order by p.opened_at desc,p.gap_id desc limit page_size
      ) x);
  elsif p_view='playbooks' then
    return (select coalesce(jsonb_agg(to_jsonb(x) order by x.class_key,x.version,x.position),'[]')
      from (
        select c.*,p.version,p.active,s.position,s.action_kind,s.toolset_key,s.estimated_usd,s.success_test,s.max_attempts,s.enabled,
          metrics.attempts,metrics.solved,metrics.actual_usd
        from pipeline.brain_roadblock_classes c
        left join pipeline.brain_playbooks p on p.class_key=c.class_key
        left join pipeline.brain_playbook_steps s on (s.class_key,s.version)=(p.class_key,p.version)
        cross join lateral (
          select count(*) as attempts,count(*) filter (where e.result->>'outcome'='solved') as solved,
            coalesce(sum((e.result->>'actual_usd')::numeric),0) as actual_usd
          from pipeline.brain_gap_progress a join pipeline.recovery_actions e on e.scope_key=a.gap_id::text
          where (a.class_key,a.version)=(p.class_key,p.version)
            and e.rule_key='brain_stall_observe' and e.result->>'position'=s.position::text
        ) metrics
        order by c.class_key,p.version,s.position limit page_size
      ) x);
  elsif p_view='digest' then
    return (select coalesce(jsonb_agg(to_jsonb(x) order by x.hour desc),'[]')
      from (select * from pipeline.brain_hourly_digest order by hour desc limit page_size) x);
  end if;
  raise exception 'Unknown roadblock view';
end $fn$;
revoke all on function security.brain_admin_read_v1(text) from public,anon,authenticated,service_role;

create function public.admin_brain_overview_v1() returns jsonb language sql stable security definer set search_path=''
as $fn$ select security.brain_admin_read_v1('overview') $fn$;
create function public.admin_brain_roadblocks_v1() returns jsonb language sql stable security definer set search_path=''
as $fn$ select security.brain_admin_read_v1('roadblocks') $fn$;
create function public.admin_brain_playbooks_v1() returns jsonb language sql stable security definer set search_path=''
as $fn$ select security.brain_admin_read_v1('playbooks') $fn$;
create function public.admin_brain_exceptions_v1() returns jsonb language sql stable security definer set search_path=''
as $fn$ select security.brain_admin_read_v1('exceptions') $fn$;
create function public.admin_brain_digest_v1() returns jsonb language sql stable security definer set search_path=''
as $fn$ select security.brain_admin_read_v1('digest') $fn$;

revoke all on function public.admin_brain_overview_v1(),public.admin_brain_roadblocks_v1(),
  public.admin_brain_playbooks_v1(),public.admin_brain_exceptions_v1(),public.admin_brain_digest_v1()
  from public,anon,authenticated,service_role;
grant execute on function public.admin_brain_overview_v1(),public.admin_brain_roadblocks_v1(),
  public.admin_brain_playbooks_v1(),public.admin_brain_exceptions_v1(),public.admin_brain_digest_v1() to authenticated;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values ('brain-roadblocks',null,'select security.brain_tick_v1()',md5('select security.brain_tick_v1()'),
  '39 * * * *','A',4,true,'live',30000,interval '3 hours','Observe existing E2 stalls and publish the hourly roadblock digest.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values ('brain-roadblocks','Platform upkeep',27,'Observe roadblocks','Checks E2 stall evidence and records the hourly roadblock digest.',6,true,null);

insert into pipeline.release_records(release,migration_version,functions)
select 's1691','20261213125000',jsonb_object_agg(s,md5(pg_get_functiondef(s::regprocedure)))
from unnest(array['security.brain_dispatch_progress_v1(bigint)','security.brain_tick_v1()','security.brain_admin_read_v1(text)',
  'public.admin_brain_overview_v1()','public.admin_brain_roadblocks_v1()','public.admin_brain_playbooks_v1()',
  'public.admin_brain_exceptions_v1()','public.admin_brain_digest_v1()']) s;
