-- CF-247 s1762 (S2-Build, 7 Dec 2026; engine defect 5, COORD-20261207-336 and -340): stored crawl pages reach their fetch plans and the auto-builder.
--   Live (09:14): the stage 5 discovery crawls stored 5,100+ pages, each against the provider (metadata kind ondemand_crawl_page), never against a fetch
--   plan. Planned addresses the crawls stored stayed "planned" with no evidence (ACAP 21 of 21, Excelsia 30 of 30, JCU 10 of 10; 2,731 course plans
--   platform-wide). The builder's fetch step skips a plan whose address already has stored evidence, and its sample (mapping_build_pages_v1) took only
--   plans in state "stored", while the fetch stage writes "fetched" (773 course plans). No crawl page had a page_text_v1 read, which the sample needs.
--   1. security.fetch_plan_attach_crawl_v1(provider): a planned row with no evidence takes the newest stored crawl page of the same provider whose
--      address is the plan's address (a trailing slash set aside), on the provider's own host, with a sha256 content hash: state fetched.
--      It binds nothing to a course: the sample still proves each course by its primary link, printed course code or exact title.
--   2. security.mapping_build_fetch_v1 attaches first, and asks page_text_v1 reads (reader container, $0) for the provider's fetched or stored course
--      plans with no read yet, at most mapping.build_text_reads_max.
--   3. security.mapping_build_pages_v1 accepts plans in state fetched as well as stored.
--   4. security.workflow_stage_v1 (fetch) attaches before it captures, so a university run does not pay again for a page a crawl stored.
-- Replaces: security.mapping_build_fetch_v1 (b1026637…), security.mapping_build_pages_v1 (bb67fafa…), security.workflow_stage_v1 (a0992daa…), exact insertions.
-- Retires: nothing.
-- One function and one setting (mapping.build_text_reads_max). No table, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.mapping_build_fetch_v1(bigint)'::regprocedure)) not like 'b1026637%' then raise exception 's1762 pre-check: mapping build fetch'; end if;
  if md5(pg_get_functiondef('security.mapping_build_pages_v1(uuid)'::regprocedure)) not like 'bb67fafa%' then raise exception 's1762 pre-check: mapping build pages'; end if;
  if md5(pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure)) not like 'a0992daa%' then raise exception 's1762 pre-check: workflow stage'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'mapping.build_text_reads_max', 'Mapping build: stored course pages read for text',
   'The mapping build asks a page text read (reader container, no spend) for at most this many of a university''s stored course pages with no read yet.',
   'number', to_jsonb(300), 10, 2000, 'pages', 9166, 'Workflow', 'security.mapping_build_fetch_v1 (s1762)', 'CF-247 s1762 (engine defect 5, COORD-20261207-336)')
on conflict do nothing;

create or replace function security.fetch_plan_attach_crawl_v1(p_provider uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1762: a planned row takes the stored crawl page of its own address (trailing slash set aside); no course is bound here
declare n integer;
begin
  with pick as (
    select distinct on (f.id) f.id plan_id, e.id evidence_id, e.content_hash sha
      from pipeline.university_fetch_plans f
      join pipeline.evidence_artifacts e
        on e.source_url in (f.url, rtrim(f.url, '/'), rtrim(f.url, '/') || '/')
       and e.metadata->>'kind' = 'ondemand_crawl_page' and e.metadata->>'provider_id' = p_provider::text
       and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' and (e.valid_to is null or e.valid_to > now())
     where f.provider_id = p_provider and f.state = 'planned' and f.evidence_id is null
       and security.provider_page_host_v1(p_provider, f.url) = 'own'
     order by f.id, e.captured_at desc nulls last, e.id
  )
  update pipeline.university_fetch_plans f
     set state = 'fetched', evidence_id = pick.evidence_id, last_sha256 = pick.sha, last_fetched_at = now(), updated_at = now()
    from pick where f.id = pick.plan_id and f.state = 'planned' and f.evidence_id is null;
  get diagnostics n = row_count;
  return n;
end $function$;
comment on function security.fetch_plan_attach_crawl_v1(uuid) is 'CF-247 s1762: planned fetch rows take the stored crawl page of their own address (own host, sha256); binds no course';
revoke all on function security.fetch_plan_attach_crawl_v1(uuid) from public, anon, authenticated, service_role;

do $p$
declare d text := pg_get_functiondef('security.mapping_build_fetch_v1(bigint)'::regprocedure);
  o1 text := $o$ select * into strict b from pipeline.mapping_builds where gap_id=p_gap for update;
$o$;
  n1 text := $n$ select * into strict b from pipeline.mapping_builds where gap_id=p_gap for update;
 perform security.fetch_plan_attach_crawl_v1(b.provider_id);  -- s1762: stored crawl pages reach their plans
$n$;
  o2 text := $o$select evidence_id,sha from pipeline.mapping_build_sample where gap_id=p_gap union$o$;
  n2 text := $n$select evidence_id,sha from pipeline.mapping_build_sample where gap_id=p_gap union
    (select e.id,e.content_hash from pipeline.university_fetch_plans f  -- s1762: the provider's stored course pages, for the sample's proof
      join catalogue.courses c on c.id=f.course_id and c.provider_id=f.provider_id and c.lifecycle_status='active' and c.open_to_international
      join pipeline.evidence_artifacts e on e.id=f.evidence_id and e.source_url=f.url and e.storage_path is not null and e.content_hash~'^[0-9a-f]{64}$'
      where f.provider_id=b.provider_id and f.kind='course' and f.state in ('stored','fetched')
      order by f.updated_at desc,f.id limit security.pipeline_num_v1('mapping.build_text_reads_max',300)::int) union$n$;
begin
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 's1762: fetch attach anchor not found once'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then raise exception 's1762: fetch text anchor not found once'; end if;
  execute replace(replace(d, o1, n1), o2, n2);
end $p$;

do $p$
declare d text := pg_get_functiondef('security.mapping_build_pages_v1(uuid)'::regprocedure);
  o text := $o$where f.provider_id=p_provider and f.state='stored' and f.kind='course'$o$;
  n text := $n$where f.provider_id=p_provider and f.state in ('stored','fetched') and f.kind='course'$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1762: pages anchor not found once'; end if;
  execute replace(d, o, n);
end $p$;

do $p$
declare d text := pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure);
  o text := $o$  elsif p_kind = 'fetch' then
$o$;
  n text := $n$  elsif p_kind = 'fetch' then
    perform security.fetch_plan_attach_crawl_v1(r.provider_id);  -- s1762: a page a crawl stored is not captured again
$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1762: stage anchor not found once'; end if;
  execute replace(d, o, n);
end $p$;
