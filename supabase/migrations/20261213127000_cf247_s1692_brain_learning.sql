-- CF-247 s1692, D68. Weekly playbook recommendations and evidenced E3 learning.
-- Replaces: nothing.
-- Retires: nothing.

insert into pipeline.brain_roadblock_classes(class_key,label,detector,scope_kind,escalation) values
  ('fee_schedule_source_missing','Qualified fee schedule source missing','official CRICOS-keyed schedule preview','module','exhausted'),
  ('qualification_dispatch_blocked','Module qualification dispatch blocked','governed module dispatch refusal','module','exhausted');

alter table pipeline.brain_roadblock_classes add column lesson_reason_codes text[] not null default '{}';
comment on column pipeline.brain_roadblock_classes.lesson_reason_codes is 'D68: exact E3 reason codes whose approved fixes can inform this class.';

update pipeline.brain_roadblock_classes
set lesson_reason_codes=case class_key
  when 'fee_schedule_source_missing' then array['fee_schedule_source_missing']
  when 'qualification_dispatch_blocked' then array['qualification_dispatch_blocked']
  when 'fee_year_missing' then array['fee_year_missing','year_context_missing']
  when 'missing_website' then array['missing_website']
  when 'reader_gap' then array['reader_gap']
  when 'identity_ambiguity' then array['identity_ambiguity'] end
where class_key in ('fee_schedule_source_missing','qualification_dispatch_blocked','fee_year_missing','missing_website','reader_gap','identity_ambiguity');

alter table pipeline.brain_playbook_steps add column success_value numeric not null default 1 check (success_value>0);
comment on column pipeline.brain_playbook_steps.success_value is 'D68: relative value of resolving a roadblock by this action, fixed for its playbook version.';

create table pipeline.brain_weekly_rankings (
  week_start timestamptz not null,
  class_key text not null,
  version integer not null,
  position integer not null,
  recommended_position integer not null check (recommended_position>0),
  sample_count integer not null check (sample_count>0),
  solved_count integer not null check (solved_count between 0 and sample_count),
  actual_usd numeric not null check (actual_usd>=0),
  median_usd numeric not null check (median_usd>=0),
  median_ms numeric not null check (median_ms>=0),
  score numeric not null check (score>=0),
  primary key (week_start,class_key,version,position),
  foreign key (class_key,version,position) references pipeline.brain_playbook_steps(class_key,version,position)
);
comment on table pipeline.brain_weekly_rankings is 'D68: immutable weekly recommendations based on settled attempts in the preceding completed week.';
revoke all on pipeline.brain_weekly_rankings from public,anon,authenticated,service_role;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values
  ('pipeline','brain.ranking_min_attempts','Minimum roadblock observations to rank an action','Counts settled attempts within the completed week.','number','3',1,1000,'attempts',3543,'Job sizes','security.brain_weekly_rank_v1','D68'),
  ('pipeline','brain.ranking_zero_cost_floor_usd','Roadblock ranking zero-cost floor','Positive denominator floor for free toolset actions.','number','0.001',0.0001,5,'USD',3544,'AI spend','security.brain_weekly_rank_v1','D68');

create function security.brain_weekly_rank_v1() returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  local_week timestamp := date_trunc('week',now() at time zone 'Australia/Sydney');
  period_start timestamptz := (local_week - interval '1 week') at time zone 'Australia/Sydney';
  period_end timestamptz := local_week at time zone 'Australia/Sydney';
  min_attempts integer := security.pipeline_num_v1('brain.ranking_min_attempts',3)::integer;
  cost_floor numeric := security.pipeline_num_v1('brain.ranking_zero_cost_floor_usd',0.001);
  ranked integer;
begin
  if not pg_try_advisory_xact_lock(hashtext('security.brain_weekly_rank_v1')) then
    return jsonb_build_object('busy',true);
  end if;

  with measured as (
    select p.class_key,p.version,s.position,s.success_value,count(*) as n,
      count(*) filter (where a.result->>'outcome'='solved') as solved,
      sum((a.result->>'actual_usd')::numeric) as actual_usd,
      percentile_disc(0.5) within group (order by (a.result->>'actual_usd')::numeric) as median_usd,
      percentile_disc(0.5) within group (order by (a.result->>'elapsed_ms')::bigint) as median_ms
    from pipeline.recovery_actions a
    join pipeline.brain_gap_progress g on a.scope_key=g.gap_id::text
    join pipeline.brain_playbooks p on (p.class_key,p.version)=(g.class_key,g.version)
    join pipeline.brain_playbook_steps s on (s.class_key,s.version)=(p.class_key,p.version)
      and s.position::text=a.result->>'position'
    where a.rule_key='brain_stall_observe' and a.at>=period_start and a.at<period_end
      and a.result->>'outcome' in ('solved','retry','exception')
      and jsonb_typeof(a.result->'actual_usd')='number' and jsonb_typeof(a.result->'elapsed_ms')='number'
    group by p.class_key,p.version,s.position,s.success_value
    having count(*)>=min_attempts
  ), scored as (
    select m.*,(m.solved::numeric/m.n)*m.success_value/greatest(m.actual_usd/m.n,cost_floor) as score,
      array_agg(m.position) over (partition by m.class_key,m.version order by m.position
        rows between unbounded preceding and unbounded following) as scored_positions
    from measured m
  )
  insert into pipeline.brain_weekly_rankings(week_start,class_key,version,position,recommended_position,
    sample_count,solved_count,actual_usd,median_usd,median_ms,score)
  select period_start,s.class_key,s.version,s.position,
    s.scored_positions[(row_number() over (partition by s.class_key,s.version order by s.score desc,s.median_ms,s.position))::integer],
    s.n,s.solved,s.actual_usd,s.median_usd,s.median_ms,s.score
  from scored s
  on conflict (week_start,class_key,version,position) do nothing;
  get diagnostics ranked=row_count;
  return jsonb_build_object('week_start',period_start,'ranked',ranked);
end $fn$;
revoke all on function security.brain_weekly_rank_v1() from public,anon,authenticated,service_role;

create view pipeline.brain_lesson_candidates with (security_invoker=true) as
select c.class_key,p.provider_id,p.area,p.field,p.reason_code,p.fix_action,p.method,p.mapping_version,
  p.resolved_holds,p.hold_events,p.fix_events
from pipeline.lesson_rule_proposals p
join pipeline.brain_roadblock_classes c on p.reason_code=any(c.lesson_reason_codes);
comment on view pipeline.brain_lesson_candidates is 'D68: class-linked proposals from the existing E3 repeat and evidence gate.';
revoke all on pipeline.brain_lesson_candidates from public,anon,authenticated,service_role;

create function public.admin_brain_learning_v1() returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare page_size integer := security.pipeline_num_v1('brain.admin_page_size',50)::integer;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(),0)<6 then
    raise exception 'Signed Platform Admin required' using errcode='42501';
  end if;
  return jsonb_build_object(
    'rankings',(select coalesce(jsonb_agg(to_jsonb(x) order by x.week_start desc,x.class_key,x.version,x.recommended_position),'[]')
      from (select * from pipeline.brain_weekly_rankings order by week_start desc,class_key,version,recommended_position limit page_size) x),
    'candidates',(select coalesce(jsonb_agg(to_jsonb(x) order by x.resolved_holds desc,x.class_key,x.provider_id,x.area,x.field,x.method),'[]')
      from (select * from pipeline.brain_lesson_candidates
        order by resolved_holds desc,class_key,provider_id,area,field,method,reason_code,fix_action,mapping_version limit page_size) x)
  );
end $fn$;
revoke all on function public.admin_brain_learning_v1() from public,anon,authenticated,service_role;
grant execute on function public.admin_brain_learning_v1() to authenticated;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values ('brain-weekly-ranking',null,'select security.brain_weekly_rank_v1()',md5('select security.brain_weekly_rank_v1()'),
  '17 15 * * 0','A',4,true,'live',30000,interval '8 days','Rank the previous completed Sydney week and retain the existing playbook version.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values ('brain-weekly-ranking','Platform upkeep',28,'Rank roadblock playbooks','Records cost and success evidence for a governed playbook review.',6,true,null);

insert into pipeline.release_records(release,migration_version,functions)
select 's1692','20261213127000',jsonb_object_agg(s,md5(pg_get_functiondef(s::regprocedure)))
from unnest(array['security.brain_weekly_rank_v1()','public.admin_brain_learning_v1()']) s;
