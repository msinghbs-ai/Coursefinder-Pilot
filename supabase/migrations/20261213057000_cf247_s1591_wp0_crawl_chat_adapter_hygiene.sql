-- CF-247 s1591 (S1-Build, 3-4 Dec 2026; overnight brief WP0.2 and WP0.3).
-- WP0.2 crawl attribution: pipeline.on_demand_requests accepts only 'claude_session' and 'admin_screen' as requested_via, so a crawl opened by a pilot
--   chat lost its lane. A new column chat holds the coordination tag (fi, aer, desc, s1; ruling C1); security.on_demand_open_v1 accepts a tag as p_via,
--   records requested_via 'claude_session' and the tag in chat; the two crawl starts pass a tag through instead of folding it to 'claude_session'.
-- WP0.3 D22 hygiene: every pipeline.uni_adapters row drops fee, intakes and host_pages from admit_fields (D18 covered the 19 mapped rows; 828 other rows
--   still listed them, 460 with admit on; nothing acts on them since D22). Their other admit fields are unchanged. The before-state is recorded.
-- Replaces: security.on_demand_open_v1 (md5 b75d3580…), security.ondemand_crawl_start_v1 (md5 7061d2b4…) and security.ondemand_discovery_crawl_v1
--           (md5 cd042403…), each in place; the admit_fields of the adapters above.
-- Retires: folding a pilot chat's lane into 'claude_session' on the request row.
-- No cron, job or switch. Nothing dropped or deleted.

do $pre$
begin
  if md5(pg_get_functiondef('security.on_demand_open_v1(text,text,uuid[],jsonb,uuid,text[])'::regprocedure)) <> 'b75d3580aab2f0d8bebd4b51129d2262' then raise exception 's1591 pre-check: on_demand_open_v1'; end if;
  if md5(pg_get_functiondef('security.ondemand_crawl_start_v1(uuid,text,text)'::regprocedure)) <> '7061d2b4386b0f61238941dab1b12009' then raise exception 's1591 pre-check: ondemand_crawl_start_v1'; end if;
  if md5(pg_get_functiondef('security.ondemand_discovery_crawl_v1(uuid,text,text[],text,text)'::regprocedure)) <> 'cd042403d0657a781c570ce87746c7a4' then raise exception 's1591 pre-check: ondemand_discovery_crawl_v1'; end if;
end $pre$;

alter table pipeline.on_demand_requests add column if not exists chat text check (chat in ('fi', 'aer', 'desc', 's1'));
comment on column pipeline.on_demand_requests.chat is 'CF-247 s1591: the pilot chat that opened the request (coordination ruling C1: fi, aer, desc, s1); null for others.';

do $edit$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('security.on_demand_open_v1(text,text,uuid[],jsonb,uuid,text[])'::regprocedure);
  o := $o$insert into pipeline.on_demand_requests(requested_via, requested_by, reason, provider_ids, toolsets, estimate, before, expires_at)
  values (p_via, coalesce(p_requested_by, auth.uid()),$o$;
  n := $n$insert into pipeline.on_demand_requests(requested_via, chat, requested_by, reason, provider_ids, toolsets, estimate, before, expires_at)
  values (case when p_via in ('fi', 'aer', 'desc', 's1') then 'claude_session' else p_via end,  -- s1591: a pilot chat's tag is kept in chat
          case when p_via in ('fi', 'aer', 'desc', 's1') then p_via end, coalesce(p_requested_by, auth.uid()),$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1591: open fragment does not occur exactly once'; end if;
  execute replace(d, o, n);
  foreach o in array array['security.ondemand_crawl_start_v1(uuid,text,text)', 'security.ondemand_discovery_crawl_v1(uuid,text,text[],text,text)'] loop
    d := pg_get_functiondef(o::regprocedure);
    if position($f$case when p_via in ('claude_session', 'admin_screen') then p_via else 'claude_session' end$f$ in d) = 0 then raise exception 's1591: via fragment missing in %', o; end if;
    execute replace(d, $f$case when p_via in ('claude_session', 'admin_screen') then p_via else 'claude_session' end$f$,
                       $f$case when p_via in ('claude_session', 'admin_screen', 'fi', 'aer', 'desc', 's1') then p_via else 'claude_session' end$f$);
  end loop;
end $edit$;

insert into pipeline.admin_control_events (area, action, target, detail, actor)
select 'uni_adapters', 'd22_admit_fields_hygiene', 'pipeline.uni_adapters',
       jsonb_build_object('change', 's1591', 'decision', 'D22 hygiene (overnight brief WP0.3)', 'rows', count(*),
                          'before', jsonb_agg(jsonb_build_object('provider_id', u.provider_id, 'admit', u.admit, 'admit_fields', u.admit_fields))), security.system_actor_id()
  from pipeline.uni_adapters u where u.admit_fields && array['fee', 'intakes', 'host_pages'];
update pipeline.uni_adapters u
   set admit_fields = array(select f from unnest(u.admit_fields) f where f not in ('fee', 'intakes', 'host_pages')),
       admit_reason = coalesce(nullif(u.admit_reason, ''), 'D22 hygiene') || ' | D22: fee, intakes and host pages have one writer (3 Dec 2026)', admit_changed_at = now(), updated_at = now()
 where u.admit_fields && array['fee', 'intakes', 'host_pages'];

do $post$
begin
  if exists (select 1 from pipeline.uni_adapters where admit_fields && array['fee', 'intakes', 'host_pages']) then raise exception 's1591 post-check: adapters still list fee, intakes or host_pages'; end if;
  if position($f$'fi', 'aer', 'desc', 's1') then p_via$f$ in pg_get_functiondef('security.ondemand_crawl_start_v1(uuid,text,text)'::regprocedure)) = 0
     or position('a pilot chat''s tag is kept in chat' in pg_get_functiondef('security.on_demand_open_v1(text,text,uuid[],jsonb,uuid,text[])'::regprocedure)) = 0 then
    raise exception 's1591 post-check: crawl attribution missing'; end if;
end $post$;
