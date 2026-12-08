-- CF-247 s1833 (S1-Build, 8 Dec 2026; COORD-20261208-455, found by SPRINT-A): the fee schedule route of mapping qualification never passed.
--   security.mapping_schedule_route_v1 read only metadata.preview of the provider's newest qualified schedule source. None of the 13 qualified
--   schedule sources has one: they were qualified before s1804, and re-registering an existing source returned existing: true and wrote
--   nothing. So every provider got {"passed": false, "bound": null}: Melbourne, Flinders and Newcastle, and the schedule-only CQU and CSU.
--   1. The route reads every qualified schedule source of the provider and takes the one with the most bound rows:
--      - the source's preview (rows bound by security.fee_schedule_bind_v1 when it was registered) when it has one;
--      - otherwise the reporting-year courses that hold an active international tuition fee from that source (rows the schedule already
--        bound and admitted).
--      It passes at mapping.schedule_only_min_rows, as before, and says which count it used (bound_from).
--   2. security.fee_schedule_source_register_v1 keeps the preview it has just computed on an existing qualification (metadata preview,
--      route, schedule_key, evidence and sha256, logged), so re-registering a schedule refreshes it. The answer is unchanged
--      (existing: true) and adds preview_written. Nothing else changes in the qualification.
-- Replaces: security.mapping_schedule_route_v1 as live on 8 Dec 2026 (prosrc md5 f71c5e29f53df2e1c1e3025a4a4c0f8d);
--   security.fee_schedule_source_register_v1 as live on 8 Dec 2026 (the existing-source answer).
-- Retires: nothing.
-- G1: no job. G2: the threshold is still mapping.schedule_only_min_rows. G3: no consumer object. Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $pre$ begin
  if (select md5(prosrc) from pg_proc where oid = 'security.mapping_schedule_route_v1(uuid)'::regprocedure) <> 'f71c5e29f53df2e1c1e3025a4a4c0f8d' then
    raise exception 's1833 pre-check: mapping_schedule_route_v1 changed';
  end if;
end $pre$;

create or replace function security.mapping_schedule_route_v1(p_provider uuid)
 returns jsonb
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1804: the fee schedule route of qualification: a qualified fee schedule source of the provider with at least mapping.schedule_only_min_rows bound rows
  -- s1833 (COORD-20261208-455): every qualified schedule source counts, the one with the most bound rows decides; a source with no preview counts the
  -- reporting-year courses holding an active international tuition fee from it (rows the schedule bound and admitted)
  with src as (
    select s.id source_id, q.id qualification_id, q.metadata->>'route' route, coalesce(q.metadata->>'schedule_key', s.metadata->>'schedule_key') schedule_key,
           case when jsonb_typeof(q.metadata->'preview') = 'object' and q.metadata->'preview' ? 'bound' then (q.metadata->'preview'->>'bound')::int
                else (select count(distinct f.course_id)::int from catalogue.course_fees f
                       where f.source_id = s.id and f.status = 'active' and f.audience = 'international' and f.fee_type = 'provider_current_tuition'
                         and f.fee_year = security.d74_reporting_year_v1()) end bound,
           case when jsonb_typeof(q.metadata->'preview') = 'object' and q.metadata->'preview' ? 'bound' then 'preview' else 'admitted_rows' end bound_from,
           q.created_at
      from pipeline.sources s join pipeline.course_fact_source_qualifications q on q.source_id = s.id
     where s.source_type = 'provider_fee_schedule' and s.provider_id = p_provider and s.status = 'active'
       and q.qualification_status = 'qualified' and 'international_fee' = any (q.admitted_domains)
  )
  select coalesce((
    select jsonb_build_object('passed', coalesce(x.bound, 0) >= security.pipeline_num_v1('mapping.schedule_only_min_rows', 5)::int,
                              'source_id', x.source_id, 'qualification_id', x.qualification_id, 'bound', x.bound, 'bound_from', x.bound_from, 'route', x.route,
                              'min_rows', security.pipeline_num_v1('mapping.schedule_only_min_rows', 5)::int, 'schedule_key', x.schedule_key,
                              'sources', (select count(*) from src))
      from src x order by coalesce(x.bound, 0) desc, x.created_at desc limit 1),
    jsonb_build_object('passed', false, 'reason', 'no qualified fee schedule source'))
$function$;

do $m$
declare
  d text;
  e_old constant text := $o$   return jsonb_build_object('registered',true,'existing',true,'source_id',src.id,'qualification_id',qual.id,'preview',preview);$o$;
  e_new constant text := $o$   -- s1833 (COORD-20261208-455): the preview just computed is kept on the existing qualification, so the fee schedule route can read it
   update pipeline.course_fact_source_qualifications q
      set metadata = coalesce(q.metadata, '{}'::jsonb) || jsonb_build_object('preview', preview, 'route', v_route, 'schedule_key', p_schedule,
                     'evidence_id', artifact.id, 'sha256', p_sha256, 'preview_written_at', now())
    where q.id = qual.id;
   insert into pipeline.admin_control_events(area,action,target,detail) values('sources','fee_schedule_preview_refresh','pipeline.sources:'||src.id,
     jsonb_build_object('schedule',p_schedule,'evidence_id',artifact.id,'sha256',p_sha256,'qualification_id',qual.id,'preview',preview,'route',v_route,
       'before',jsonb_build_object('preview',qual.metadata->'preview','route',qual.metadata->'route')));
   return jsonb_build_object('registered',true,'existing',true,'source_id',src.id,'qualification_id',qual.id,'preview',preview,'preview_written',true);$o$;
begin
  d := pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure);
  if (length(d) - length(replace(d, e_old, ''))) / length(e_old) <> 1 then raise exception 's1833: register anchor not found exactly once'; end if;
  execute replace(d, e_old, e_new);
  if position('fee_schedule_preview_refresh' in (select prosrc from pg_proc where oid = 'security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure)) = 0 then
    raise exception 's1833 post-check: the register edit is not in the live body';
  end if;
end $m$;
