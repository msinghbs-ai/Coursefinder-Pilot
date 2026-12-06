-- CF-247 s1717. Preserve returned map URLs and classify first-party policy candidates without re-reading the provider for each URL.
-- Replaces: public.svc_ondemand_site_map_store_v1(uuid,text[],numeric,text), security.provider_crawl_root_v1(uuid).
-- Retires: nothing.
do $pre$ begin
 if md5(pg_get_functiondef('public.svc_ondemand_site_map_store_v1(uuid,text[],numeric,text)'::regprocedure)) is distinct from 'a1ea1ee4443256d20d86bf4bb55f0f2d'
 then raise exception 's1717: live map callback has changed'; end if;
 if md5(pg_get_functiondef('security.provider_crawl_root_v1(uuid)'::regprocedure)) is distinct from '167acde5e985de623deed907cc72f9bc'
 then raise exception 's1717: live provider crawl-root resolver changed'; end if;
end $pre$;

create or replace function security.provider_crawl_root_v1(p_provider uuid) returns text language sql stable security definer set search_path='' as $fn$
 with latest as (
   select mapping from pipeline.uni_adapter_mapping_versions where provider_id=p_provider and state<>'retired'
   order by version desc limit 1
 ), candidates as (
   select case s->>'class' when 'course_directory' then 1 else 2 end priority,ord,
     split_part(btrim(s->>'url'),'#',1) url from latest
   cross join lateral jsonb_array_elements(case when jsonb_typeof(mapping->'sources')='array' then mapping->'sources' else '[]' end)
     with ordinality source(s,ord) where s->>'class' in ('course_directory','website')
   union all select 3,0,split_part(btrim(website),'#',1) from catalogue.providers where id=p_provider
 ), transport as (
   select priority,ord,regexp_replace(url,'^http://','https://','i') url from candidates
 )
 select url from transport where url ~ '^https://[a-zA-Z0-9.-]+([/?][^[:space:][:cntrl:]]*)?$'
   and position(chr(92) in url)=0 and security.provider_page_host_v1(p_provider,url)='own'
 order by priority,ord limit 1;
$fn$;

create table pipeline.site_map_returns (
 map_id uuid primary key references pipeline.university_site_maps(id),
 urls text[] not null, credits numeric not null check(credits>=0), received_at timestamptz not null default now()
);
comment on table pipeline.site_map_returns is 'Stores each paid map response before classification so the original URL list can be replayed without another vendor call.';
alter table pipeline.site_map_returns enable row level security;
revoke all on pipeline.site_map_returns from public,anon,authenticated,service_role;

create function public.svc_site_map_return_v1(p_map uuid,p_urls text[],p_credits numeric) returns boolean
language plpgsql security definer set search_path='' as $fn$
begin
 if p_urls is null or p_credits is null or p_credits<0 then return false; end if;
 perform 1 from pipeline.university_site_maps where id=p_map and state in ('starting','done') for update;
 if not found then return false; end if;
 insert into pipeline.site_map_returns(map_id,urls,credits) values(p_map,p_urls,p_credits) on conflict do nothing;
 return exists(select from pipeline.site_map_returns where map_id=p_map and urls=p_urls and credits=p_credits);
end $fn$;
revoke all on function public.svc_site_map_return_v1(uuid,text[],numeric) from public,anon,authenticated;
grant execute on function public.svc_site_map_return_v1(uuid,text[],numeric) to service_role;

CREATE OR REPLACE FUNCTION public.svc_ondemand_site_map_store_v1(p_map uuid, p_urls text[], p_credits numeric, p_error text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m pipeline.university_site_maps%rowtype; v_site text; v_pat text; v_on text[]; v_planned int := 0; v_stored int := 0; v_counts jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into m from pipeline.university_site_maps x where x.id = p_map and x.state = 'starting' for update;
  if m.id is null then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_MAP'); end if;
  perform security.spend_settle_v1(m.reservation_key, coalesce(p_credits, case when p_error is null then 1 else 0 end), case when p_error is null then 'site map done' else 'site map failed: ' || left(p_error, 120) end);
  perform security.on_demand_close_v1(m.request_id);
  if p_error is not null then
    update pipeline.university_site_maps set state = 'failed', refused = left(p_error, 300), credits = coalesce(p_credits, 0), finished_at = now() where id = p_map;
    if m.run_id is not null then
      insert into pipeline.university_run_steps (run_id, step, detail) values (m.run_id, 'map', jsonb_build_object('map_id', p_map, 'error', left(p_error, 300)));
      update pipeline.university_runs set report = report || jsonb_build_object('map_failed', coalesce(report->'map_failed', '{}'::jsonb) || jsonb_build_object(p_map::text, left(p_error, 200))) where id = m.run_id;
      perform security.university_run_plan_gate_v1(m.run_id);  -- s1657
    end if;
    return jsonb_build_object('ok', true, 'state', 'failed');
  end if;
  -- s1657: the map's own host (the website or an approved extra domain), without www or path
  v_site := lower(regexp_replace(regexp_replace(m.root_url, '^https?://(www\.)?', '', 'i'), '[/:?#].*$', ''));
  -- s1657: a course page also fits the course-page pattern of the university's active fees or intakes mapping, when it has one
  v_pat := (select nullif(x.mapping->>'url_pattern', '') from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions x on x.provider_id = s.provider_id and x.version = s.active_version
             where s.provider_id = m.provider_id and s.module in ('fees', 'intakes') and s.active_version is not null order by s.module limit 1);
  -- only the university's own site (or its subdomains), under the include paths when given, without fragments
  v_on := array(select distinct regexp_replace(u, '#.*$', '') from unnest(coalesce(p_urls, '{}'::text[])) u
                 where lower(regexp_replace(regexp_replace(u, '^https?://', '', 'i'), '[/:?#].*$', '')) ~ ('(^|\.)' || replace(v_site, '.', '\.') || '$')
                   and (cardinality(m.include_paths) = 0 or exists (select 1 from unnest(m.include_paths) ip where coalesce(substring(u from '^https?://[^/]+(/[^?#]*)'), '/') like ip || '%')));
  -- Stream B keeps eligible first-party policy candidates before the university course classifier narrows the map.
  if exists(select from pipeline.small_provider_runs b where b.map_id=p_map and b.provider_id=m.provider_id)
    and security.small_provider_eligible_v1(m.provider_id) then
    with urls as materialized (
      select x.url,substring(x.url from '^https://([^/]+)') host,
        lower(substring(x.url from '^https://[^/]+(/[^?#]*)')) path
      from unnest(v_on) x(url) where x.url ~ '^https://[A-Za-z0-9.-]+(/|$)'
    ), hosts as materialized (
      select h.host,security.provider_page_host_v1(m.provider_id,'https://'||h.host||'/')='own' owned
      from (select distinct host from urls) h
    )
    insert into pipeline.small_provider_map_pages(map_id,class_key,url)
    select p_map,k.class_key,u.url from urls u join hosts h on h.host=u.host and h.owned
    join pipeline.small_provider_page_classes k on u.path ~ k.url_path_pattern
    on conflict do nothing;
  end if;
  -- the plan (C73): a course page carries the course's own code or its exact title slug; fee lists, calendars and English policy pages by their words
  -- s1655: set-based, by equality: the address's path tokens against course codes, its path segments against exact title slugs (one course only)
  with u as (select x u, lower(x) l, regexp_replace(lower(x), '^https?://[^/]+', '') path from unnest(v_on) x),
  c as (select co.id, lower(nullif(btrim(co.course_code), '')) code,
               nullif(trim(both '-' from regexp_replace(lower(coalesce(co.canonical_title, co.display_title, '')), '[^a-z0-9]+', '-', 'g')), '') slug
          from catalogue.courses co where co.provider_id = m.provider_id and co.lifecycle_status = 'active'),
  -- s1657: the university's own course code, learned from the course's bound page address (its last token with a digit, not a year): Monash's
  -- pages carry m3709 where course_code holds the CRICOS code; a token two courses share is not used
  own0 as (select g.course_id, lower(substring(regexp_replace(e.source_url, '[?#].*$', '') from '([A-Za-z0-9]*[0-9][A-Za-z0-9]*)/?$')) oc
             from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e on e.id = g.evidence_id join catalogue.courses co on co.id = g.course_id
            where co.provider_id = m.provider_id and co.lifecycle_status = 'active' and g.status = 'bound'),
  own as (select o.oc, min(o.course_id::text)::uuid course_id from own0 o where o.oc ~ '^[a-z0-9]{4,}$' and o.oc !~ '^(19|20)[0-9]{2}$'
           group by o.oc having count(distinct o.course_id) = 1),
  tok as (select distinct u.u, t.t from u cross join lateral regexp_split_to_table(u.path, '[^a-z0-9]+') t(t) where length(t.t) >= 4),
  seg as (select distinct u.u, s.s from u cross join lateral regexp_split_to_table(regexp_replace(u.path, '[?#].*$', ''), '/') s(s) where s.s <> ''),
  bycode as (select z.u, (array_agg(z.id order by z.l desc, z.id))[1] id
               from (select tok.u, c.id, length(c.code) l from tok join c on c.code = tok.t and c.code ~ '^[a-z0-9]{4,}$'
                     union all select tok.u, own.course_id, length(own.oc) from tok join own on own.oc = tok.t) z group by z.u),
  byslug as (select seg.u, case when count(distinct c.id) = 1 then min(c.id::text)::uuid end id from seg join c on c.slug = seg.s group by seg.u),
  k as (select u.u, case when v_pat is null or u.u ~* v_pat then coalesce(bc.id, bs.id) end course_id,
               case when v_pat is not null and u.u !~* v_pat then null when bc.id is not null then 'code' when bs.id is not null then 'title_slug' end match_by,
               case when (bc.id is not null or bs.id is not null) and (v_pat is null or u.u ~* v_pat) then 'course'
                    when u.l ~ '(fee|tuition)' then 'fee_list'
                    when u.l ~ '(academic-calendar|key-dates|important-dates|term-dates|semester-dates|teaching-periods|calendar)' then 'calendar'
                    when u.l ~ '(english-language|english-requirements|english-proficiency|elp|ielts)' then 'english_policy' end kind
          from u left join bycode bc on bc.u = u.u left join byslug bs on bs.u = u.u),
  ins as (insert into pipeline.university_fetch_plans (provider_id, url, kind, course_id, match_by, map_id, evidence_id, state)
          select m.provider_id, k.u, k.kind, k.course_id, k.match_by, p_map, e.id, case when e.id is null then 'planned' else 'stored' end
            from k left join lateral (select ea.id from pipeline.evidence_artifacts ea where lower(ea.source_url) = lower(k.u) and ea.storage_path is not null
                                       order by ea.captured_at desc nulls last limit 1) e on true
           where k.kind is not null
          on conflict (provider_id, url) do update set map_id = excluded.map_id, course_id = coalesce(excluded.course_id, pipeline.university_fetch_plans.course_id),
                                                    match_by = coalesce(excluded.match_by, pipeline.university_fetch_plans.match_by), updated_at = now()
          returning kind, state)
  select coalesce(jsonb_object_agg(z.kind, z.n), '{}'::jsonb), coalesce(sum(z.n) filter (where true), 0)::int, coalesce(sum(z.s), 0)::int into v_counts, v_planned, v_stored
    from (select kind, count(*) n, count(*) filter (where state = 'stored') s from ins group by kind) z;
  update pipeline.university_site_maps set state = 'done', urls_total = coalesce(cardinality(p_urls), 0), urls_on_site = cardinality(v_on), planned = v_planned,
         already_stored = v_stored, credits = coalesce(p_credits, 1), finished_at = now() where id = p_map;
  if m.run_id is not null then
    insert into pipeline.university_run_steps (run_id, step, n_in, n_out, credits, detail)
    values (m.run_id, 'map', coalesce(cardinality(p_urls), 0), cardinality(v_on), coalesce(p_credits, 1), jsonb_build_object('map_id', p_map, 'method', 'map_filter_scrape')),
           (m.run_id, 'plan', cardinality(v_on), v_planned, 0, jsonb_build_object('map_id', p_map, 'by_kind', v_counts, 'already_stored', v_stored, 'method', 'plan_fetch_extract'));
    update pipeline.university_runs set report = report || jsonb_build_object('plan', coalesce(report->'plan', '{}'::jsonb) || jsonb_build_object(p_map::text, jsonb_build_object('by_kind', v_counts, 'already_stored', v_stored))) where id = m.run_id;
    perform security.university_run_plan_gate_v1(m.run_id);  -- s1657: once every map of the run has answered
  end if;
  return jsonb_build_object('ok', true, 'state', 'done', 'urls', coalesce(cardinality(p_urls), 0), 'on_site', cardinality(v_on), 'planned', v_planned, 'already_stored', v_stored, 'by_kind', v_counts);
end $function$;

create function security.site_map_store_retry_v1() returns integer language plpgsql security definer set search_path='' as $fn$
declare saved record; n integer:=0;
begin
 for saved in select r.* from pipeline.site_map_returns r join pipeline.university_site_maps m on m.id=r.map_id
   where m.state='starting' order by r.received_at limit security.pipeline_num_v1('fetch.batch_per_tick',10)::int for update of m skip locked loop
   perform public.svc_ondemand_site_map_store_v1(saved.map_id,saved.urls,saved.credits,null);
   n:=n+1;
 end loop;
 return n;
end $fn$;
revoke all on function security.site_map_store_retry_v1() from public,anon,authenticated,service_role;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,note)
select 'site-map-store-retry',null,'select security.site_map_store_retry_v1()',md5('select security.site_map_store_retry_v1()'),schedule,rollup_group,
 priority+1,true,mode,expected_ms,'Retry classification of durable map returns using the existing paid result.' from pipeline.rollup_targets where target_code='workflow-dispatch';
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('site-map-store-retry','Platform upkeep',20,'Recover stored site maps','Completes classification of retained paid responses when the callback failed.',6,true,null);
insert into pipeline.release_records(release,migration_version,functions)
select 's1717','20261213143500',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure))) from unnest(array[
 'public.svc_ondemand_site_map_store_v1(uuid,text[],numeric,text)','public.svc_site_map_return_v1(uuid,text[],numeric)',
 'security.site_map_store_retry_v1()','security.provider_crawl_root_v1(uuid)']) f;
-- CF-247 s1717. Forced rollback only. Retain and classify a 5,000-address result, with no network call.
do $cases$
declare m pipeline.university_site_maps; urls text[]; root text; policy text; ans jsonb; saved_at timestamptz;
begin
 select x.* into strict m from pipeline.small_provider_runs r join pipeline.university_site_maps x on x.id=r.map_id
 where cardinality(x.include_paths)=0 order by (x.state='starting') desc,x.id limit 1;
 root:=rtrim(m.root_url,'/');
 update catalogue.providers set website=regexp_replace(root,'^https://','http://') where id=m.provider_id;
 if security.provider_crawl_root_v1(m.provider_id) is null or security.provider_crawl_root_v1(m.provider_id) !~ '^https://' then
   raise exception 'registered HTTP website has no HTTPS crawl root'; end if; policy:=root||'/international/tuition-fees/s1717-probe';
 select array_agg(root||'/s1717-map-item/'||i order by i) into urls from generate_series(1,4998) i;
 urls:=urls||array[policy,'https://unrelated.invalid/international/tuition-fees'];
 update pipeline.university_site_maps set state='starting' where id=m.id;
 if not public.svc_site_map_return_v1(m.id,urls,1) or not public.svc_site_map_return_v1(m.id,urls,1) then raise exception 'original result not retained idempotently'; end if;
 if public.svc_site_map_return_v1(m.id,array[policy],1) then raise exception 'replacement of retained response allowed'; end if;
 select received_at into strict saved_at from pipeline.site_map_returns where map_id=m.id and cardinality(pipeline.site_map_returns.urls)=5000;
 ans:=public.svc_ondemand_site_map_store_v1(m.id,urls,1,null);
 if ans->>'state' is distinct from 'done' or (ans->>'on_site')::int<>4999 then raise exception 'incomplete map %',ans; end if;
 if not exists(select from pipeline.small_provider_map_pages where map_id=m.id and url=policy and class_key='fee_schedule')
 or exists(select from pipeline.small_provider_map_pages where map_id=m.id and url like 'https://unrelated.invalid/%') then raise exception 'first-party policy membership changed'; end if;
 if public.svc_ondemand_site_map_store_v1(m.id,urls,1,null)->>'code' is distinct from 'UNKNOWN_MAP' then raise exception 'completed map processed twice'; end if;
end $cases$;
