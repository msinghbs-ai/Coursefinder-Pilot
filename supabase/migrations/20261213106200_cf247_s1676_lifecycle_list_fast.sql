-- CF-247 s1676 (S2-Build, 6 Dec 2026; COORD-20261206-211, main-green-fix): the Layer 1 lifecycle list no longer slows the Layer 1 read.
--   Main went red after s1672: the deployed spec layer1-operations-deployed.spec.mjs:46 timed out waiting for [data-l1-source] rows on the Layer 1
--   Register. s1672 added course_lifecycle_proposals to security.admin_layer1_operations_read, through security.layer1_course_lifecycle_list_v1,
--   which took 3.2 s (it joined every course to admin_control_events by casting the course id to text, so no index applied), pushing the read past
--   the time the screen waits.
--   Fix: the list reads the layer1 events through admin_control_events_area_created_idx and joins courses by primary key (8.6 ms measured); a proposal
--   closes on a later course_lifecycle_decided or course_lifecycle_proposal_withdrawn (C86; s1673 carried the second, which this release now holds).
-- Replaces: security.layer1_course_lifecycle_list_v1 (md5 c1af61f7…), whole (S2-Build's own, s1672).
-- Retires: the text-cast join.
-- No table, setting, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.layer1_course_lifecycle_list_v1(uuid)'::regprocedure)) not like 'c1af61f7%' then raise exception 's1676 pre-check: lifecycle list'; end if;
end $pre$;

create or replace function security.layer1_course_lifecycle_list_v1(p_provider uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1676: the layer1 events by the area index, then courses by primary key
  with ev as (select e.id, e.target, e.action, e.detail, e.created_at from pipeline.admin_control_events e
               where e.area = 'layer1' and e.action in ('course_lifecycle_proposal', 'course_lifecycle_decided', 'course_lifecycle_proposal_withdrawn')
                 and e.target ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'),
       p as (select distinct on (ev.target) ev.* from ev where ev.action = 'course_lifecycle_proposal' order by ev.target, ev.created_at desc),
       o as (select p.* from p where not exists (select 1 from ev d where d.target = p.target and d.action <> 'course_lifecycle_proposal' and d.created_at > p.created_at))
  select coalesce(jsonb_agg(jsonb_build_object('course_id', c.id, 'provider_id', c.provider_id, 'course_code', c.course_code, 'title', coalesce(c.display_title, c.canonical_title),
                                               'reason', o.detail->>'reason', 'successor_course_id', o.detail->>'successor_course_id', 'evidence_id', o.detail->>'evidence_id',
                                               'proposed_at', o.created_at, 'proposed_by', coalesce(o.detail->>'by', o.detail->>'lane'), 'event_id', o.id) order by o.created_at), '[]'::jsonb)
    from o join catalogue.courses c on c.id = o.target::uuid
   where p_provider is null or c.provider_id = p_provider
$function$;
comment on function security.layer1_course_lifecycle_list_v1(uuid) is
  'CF-247 s1672, s1676 (C86): courses on the Layer 1 lifecycle list: the latest course_lifecycle_proposal with no later course_lifecycle_decided or course_lifecycle_proposal_withdrawn';
