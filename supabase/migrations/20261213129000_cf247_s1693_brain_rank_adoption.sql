-- CF-247 s1693, D68. Apply a weekly recommendation through the existing E3 decision and audit.
-- Replaces: public.admin_lesson_rule_batch_v1(uuid,jsonb,text).
-- Retires: nothing.

update pipeline.brain_roadblock_classes
set lesson_reason_codes=array['job_overdue','workflow_run_overdue','workflow_stage_too_old']
where class_key='stall';

create function security.brain_adopt_ranking_v1(
  p_class text, p_version integer, p_week timestamptz, p_candidate_reason text
) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  next_version integer;
  active_version integer;
  ranked_count integer;
  changes integer;
begin
  -- Serialise version publication for one class, including concurrent decisions in different batches.
  perform 1 from pipeline.brain_roadblock_classes c
   where c.class_key=p_class and p_candidate_reason=any(c.lesson_reason_codes)
   for update;
  if not found then raise exception 'INVALID_INPUT: the evidenced reason does not match this roadblock class'; end if;

  select p.version into active_version from pipeline.brain_playbooks p where p.class_key=p_class and p.active;
  if active_version is null or active_version is distinct from p_version then
    raise exception 'INVALID_INPUT: the active playbook version has changed';
  end if;
  if p_week is null or p_week is distinct from (
    select max(w.week_start) from pipeline.brain_weekly_rankings w where (w.class_key,w.version)=(p_class,p_version)
  ) then raise exception 'INVALID_INPUT: select the latest recommendation for the active playbook'; end if;

  select count(*),count(*) filter(where w.position<>w.recommended_position)
    into ranked_count,changes
  from pipeline.brain_weekly_rankings w
  where (w.week_start,w.class_key,w.version)=(p_week,p_class,p_version);
  if ranked_count=0 or changes=0 then raise exception 'INVALID_INPUT: the recommendation makes no change'; end if;

  select max(version)+1 into next_version from pipeline.brain_playbooks where class_key=p_class;
  insert into pipeline.brain_playbooks(class_key,version) values (p_class,next_version);
  insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,
    success_test,max_attempts,enabled,success_value)
  select s.class_key,next_version,coalesce(w.recommended_position,s.position),s.action_kind,s.toolset_key,s.estimated_usd,
    s.success_test,s.max_attempts,s.enabled,s.success_value
  from pipeline.brain_playbook_steps s
  left join pipeline.brain_weekly_rankings w on
    (w.week_start,w.class_key,w.version,w.position)=(p_week,s.class_key,s.version,s.position)
  where (s.class_key,s.version)=(p_class,p_version)
  order by s.position;

  update pipeline.brain_playbooks set active=false where (class_key,version)=(p_class,p_version);
  update pipeline.brain_playbooks set active=true where (class_key,version)=(p_class,next_version);
  return jsonb_build_object('class_key',p_class,'previous_version',p_version,'version',next_version,
    'week_start',p_week,'ranked_steps',ranked_count,'changed_positions',changes);
end $fn$;
revoke all on function security.brain_adopt_ranking_v1(text,integer,timestamptz,text) from public,anon,authenticated,service_role;

do $patch$
declare
  definition text := pg_get_functiondef('public.admin_lesson_rule_batch_v1(uuid,jsonb,text)'::regprocedure);
  anchor text := $old$        else raise exception 'INVALID_INPUT: unsupported rule configuration';$old$;
  extension text := $new$        when 'brain_playbook' then
          applied := security.brain_adopt_ranking_v1(spec->>'class_key',(spec->>'version')::integer,
            (spec->>'week_start')::timestamptz,item.candidate_key->>'reason_code');
$new$;
begin
  if md5(definition)<>'4e813b068190370476fabc175841df07'
    or (length(definition)-length(replace(definition,anchor,'')))/length(anchor)<>1
    then raise exception 's1693: the E3 review function baseline changed'; end if;
  execute replace(definition,anchor,extension||anchor);
end $patch$;

insert into pipeline.release_records(release,migration_version,functions)
select 's1693','20261213129000',jsonb_object_agg(s,md5(pg_get_functiondef(s::regprocedure)))
from unnest(array['security.brain_adopt_ranking_v1(text,integer,timestamptz,text)',
  'public.admin_lesson_rule_batch_v1(uuid,jsonb,text)']) s;
