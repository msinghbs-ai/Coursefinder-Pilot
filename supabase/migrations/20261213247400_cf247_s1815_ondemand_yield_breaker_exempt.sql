-- CF-247 s1815 (S2-Dev-B, 8 Dec 2026; COORD-20261208-427 item 8; Platform Admin "Yes to all", 8 Dec 2026 09:24): the Cloudflare reader's
--   yield breaker (s1512: a domain is held after cloudflare_reader.breaker_jobs runs or breaker_usd spend with no credited canonical
--   admission) stops on-demand work (domain ondemand, route fields-v1): its readings are admitted by D74 and the course runs, which do not
--   credit Cloudflare runs, so the breaker trips on work that is admitting (696 ondemand runs in the last day). On-demand work is held only
--   by the account's own limits (CLAUDE.md, Platform Admin 12 Nov 2026 21:07).
--   A domain may now be exempt from the yield breaker by a setting, cloudflare_reader.breaker_exempt.<domain> (1 exempt, 0 not; the default
--   for a domain with no setting is 0). Seeded: cloudflare_reader.breaker_exempt.ondemand = 1. The day and month budget gates, the slots and
--   the route switches still apply to every domain. One guarded in-place edit (live body md5 checked first).
-- Replaces: public.svc_cloudflare_reader_v1 as live on 8 Dec 2026 (body md5 7726c036ff5d7fbdc635286370b9b6bf).
-- Retires: nothing.
-- G1: no job. G2: one setting. G3: no consumer object. Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','cloudflare_reader.breaker_exempt.ondemand','Cloudflare reader: on-demand exempt from the yield breaker',
  '1: on-demand reads (route fields-v1) are not held by the yield breaker; the day and month budget gates, slots and route switches still apply. 0: the breaker applies.',
  'number','1',0,1,'switch',1595,'Services & limits','public.svc_cloudflare_reader_v1','s1815 COORD-20261208-427 item 8')
on conflict do nothing;

do $m$
declare
  d text;
  a_old constant text := $o$    -- s1512: the yield breaker, since the domain's last credited admission or logged reset
    if v_dom is not null then$o$;
  a_new constant text := $o$    -- s1512: the yield breaker, since the domain's last credited admission or logged reset
    -- s1815 (item 8): a domain whose setting cloudflare_reader.breaker_exempt.<domain> is 1 is not held by it (the budget gates above still hold)
    if v_dom is not null and security.pipeline_num_v1('cloudflare_reader.breaker_exempt.' || v_dom, 0) < 1 then$o$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure) <> '7726c036ff5d7fbdc635286370b9b6bf' then
    raise exception 'pre-check: svc_cloudflare_reader_v1 changed';
  end if;
  d := pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure);
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 'edit: the yield breaker is not found exactly once'; end if;
  execute replace(d, a_old, a_new);
  if position('s1815 (item 8)' in (select prosrc from pg_proc where oid = 'public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure)) = 0 then
    raise exception 'post-check: the s1815 edit is not in the live body';
  end if;
end $m$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('setting', 'cloudflare_reader.breaker_exempt.ondemand', 'Platform', 'Enrichment', 'On-demand Cloudflare reads are not held by the yield breaker (budget gates still apply)', 'active', 's1815', 'COORD-20261208-427 item 8')
on conflict do nothing;
