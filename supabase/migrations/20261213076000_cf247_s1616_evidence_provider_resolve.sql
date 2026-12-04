-- CF-247 s1616 (S2-Build, 4 Dec 2026; COORD-20261204-109 (1), lesson T2): a stored course page finds its university, so its mapping is attached.
--   24,124 stored pages are bound to a course in pipeline.coverage_course_pages; 23,766 of them have evidence_artifacts.entity_id null and carry the
--   course only in metadata.course_id (none carries metadata.provider_id). public.svc_ondemand_submit_v1 and public.svc_reader_job_items_v1 found a
--   page's university only from entity_id or metadata.provider_id, so these pages went to the reader with no university and fields_v1 read them with no
--   mapping (measured 4 Dec: 1 fee in 1,099 pages without the mapping, 128 with it passed explicitly).
--   (a) pipeline.evidence_provider_v1(entity_id, metadata, evidence_id) is the one rule: the course in entity_id, else metadata.provider_id (the two
--       existing sources, first, so nothing that resolved before changes), else the course in metadata.course_id, else the university of the courses
--       bound to the page when they are all one university. Otherwise null.
--   (b) public.svc_reader_job_items_v1 and public.svc_ondemand_submit_v1 use it (one exact replacement and three, each counted).
--   (c) entity_id is backfilled where it is unambiguous: entity_id null, metadata.course_id a registered course, and that course the page's only bound
--       course (22,727 pages). The 1,039 others (bound to several courses, or the binding names another course) keep entity_id null; they still find
--       their university through (a), because no binding spans two universities. Every backfilled row is recorded in
--       pipeline.evidence_entity_backfills (before null, after the course).
-- Replaces: public.svc_reader_job_items_v1 (md5 d66ef373…) and public.svc_ondemand_submit_v1 (md5 74de77bc…), in place.
-- Retires: resolving a stored page's university only from entity_id or metadata.provider_id.
-- No cron, job or setting. Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_reader_job_items_v1(uuid[])'::regprocedure)) <> 'd66ef373a46cdfed0c7991fff03f5a4d' then
    raise exception 's1616 pre-check: public.svc_reader_job_items_v1'; end if;
  if md5(pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) <> '74de77bc31a48a5b563bc3107caa19ef' then
    raise exception 's1616 pre-check: public.svc_ondemand_submit_v1'; end if;
  if to_regprocedure('pipeline.evidence_provider_v1(uuid,jsonb,uuid)') is not null then raise exception 's1616 pre-check: resolver exists'; end if;
end $pre$;

create function pipeline.evidence_provider_v1(p_entity uuid, p_meta jsonb, p_evidence uuid)
returns uuid
language sql
stable
security definer
set search_path to ''
as $function$
  select coalesce(
    (select c.provider_id from catalogue.courses c where c.id = p_entity),
    case when p_meta->>'provider_id' ~ '^[0-9a-f-]{36}$' then (p_meta->>'provider_id')::uuid end,
    (select c.provider_id from catalogue.courses c where p_meta->>'course_id' ~ '^[0-9a-f-]{36}$' and c.id = (p_meta->>'course_id')::uuid),
    (select min(c.provider_id::text)::uuid from pipeline.coverage_course_pages cp join catalogue.courses c on c.id = cp.course_id
      where cp.evidence_id = p_evidence and cp.status = 'bound' having count(distinct c.provider_id) = 1));
$function$;
comment on function pipeline.evidence_provider_v1(uuid, jsonb, uuid) is
  'CF-247 s1616 (T2): a stored page''s university: entity_id course, metadata.provider_id, metadata.course_id, else its bound courses when one university';
revoke all on function pipeline.evidence_provider_v1(uuid, jsonb, uuid) from public, anon, authenticated;

create table pipeline.evidence_entity_backfills (
  evidence_id uuid primary key references pipeline.evidence_artifacts(id),
  entity_before uuid,
  entity_after uuid not null,
  rule text not null,
  change text not null,
  backfilled_at timestamptz not null default now()
);
comment on table pipeline.evidence_entity_backfills is 'CF-247 s1616 (T2): stored pages whose entity_id was set from metadata.course_id because that course is the page''s only bound course; before and after';
alter table pipeline.evidence_entity_backfills enable row level security;
revoke all on table pipeline.evidence_entity_backfills from public, anon, authenticated;
grant select on table pipeline.evidence_entity_backfills to service_role;

do $edit$
declare d text; o text; n text; k int;
begin
  o := $o$coalesce(c.provider_id, case when e.metadata->>'provider_id' ~ '^[0-9a-f-]{36}$' then (e.metadata->>'provider_id')::uuid end)$o$;
  n := $n$pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) /* s1616 */$n$;
  d := pg_get_functiondef('public.svc_reader_job_items_v1(uuid[])'::regprocedure);
  k := (length(d) - length(replace(d, o, ''))) / length(o);
  if k <> 1 then raise exception 's1616: items resolver found % times, expected 1', k; end if;
  execute replace(d, o, n);
  d := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  k := (length(d) - length(replace(d, o, ''))) / length(o);
  if k <> 3 then raise exception 's1616: submit resolver found % times, expected 3', k; end if;
  execute replace(d, o, n);
end $edit$;

with x as (
  select e.id, (e.metadata->>'course_id')::uuid course_id
    from pipeline.evidence_artifacts e
   where e.entity_id is null and e.metadata->>'course_id' ~ '^[0-9a-f-]{36}$'
     and exists (select 1 from pim.entity_registry r where r.id = (e.metadata->>'course_id')::uuid)
     and (select count(distinct cp.course_id) from pipeline.coverage_course_pages cp where cp.evidence_id = e.id and cp.status = 'bound') = 1
     and exists (select 1 from pipeline.coverage_course_pages cp where cp.evidence_id = e.id and cp.status = 'bound' and cp.course_id = (e.metadata->>'course_id')::uuid)
), r as (
  insert into pipeline.evidence_entity_backfills (evidence_id, entity_before, entity_after, rule, change)
  select x.id, null, x.course_id, 'metadata.course_id is the only bound course', 's1616' from x
  returning evidence_id, entity_after
)
update pipeline.evidence_artifacts e set entity_id = r.entity_after from r where e.id = r.evidence_id and e.entity_id is null;
