-- CF-247 PR-C item C2 (9 Dec 2026, S2-Build; COORD-20261209-023; PR-C approved by name by the Platform Admin 9 Dec 17:45 AEDT). Closes P9.
-- Crawl cooldown check from a setting. Nothing stopped a whole-site crawl of a university crawled days before (RMIT 18,356 captures of 4,075
-- pages, 81% never linked to a course; UQ 3,798 captures in 7 days). COORD-20261209-018 made it a working rule ("no whole-site crawl of a
-- university host crawled in the last 30 days (firecrawl central_refresh_days)"); this makes it an engine check. Both whole-site crawl routes
-- (security.ondemand_crawl_start_v1 and security.ondemand_discovery_crawl_v2) refuse HELD:CRAWL_COOLDOWN while the provider has a whole-site
-- crawl (not a single-page capture) started within the existing setting firecrawl.central_refresh_days; the refusal names the date it ends.
-- A failed crawl that stored no page does not count. Setting the value to 0 turns the check off. Single named pages
-- (ondemand_page_capture_v2) are not affected.
-- Guards: each live body is md5-checked and each edit point must be found exactly once. G1: no job. G2: the cooldown is the existing setting
-- firecrawl.central_refresh_days (its used_by line names the new reader). G3: no consumer object. No spend. No catalogue value. Nothing is
-- dropped or deleted.
-- Replaces: security.ondemand_crawl_start_v1 (prosrc md5 e70fc28d0211458ab772706a878c55cf), security.ondemand_discovery_crawl_v2
--   (e4a1e2c2e719fc13f5b8e679b60a1af5): a whole-site crawl inside the cooldown is refused
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

create or replace function security.crawl_cooldown_refusal_v1(p_provider uuid) returns text
language sql stable security definer set search_path to ''
as $function$
  -- PR-C C2: HELD:CRAWL_COOLDOWN (with the date it ends) while the provider has a whole-site crawl started within firecrawl.central_refresh_days
  select 'HELD:CRAWL_COOLDOWN until ' || to_char((max(c.created_at) + make_interval(days => s.d)) at time zone 'Australia/Melbourne', 'YYYY-MM-DD HH24:MI')
         || ' (firecrawl.central_refresh_days ' || s.d || ')'
    from pipeline.ondemand_crawls c, (select greatest(0, security.fc_setting_num_v1('central_refresh_days', 30))::int d) s
   where c.provider_id = p_provider and c.page_url is null and s.d > 0 and c.created_at > now() - make_interval(days => s.d)
     and (c.state in ('starting', 'running', 'done') or (c.state = 'failed' and c.pages_stored > 0))
   group by s.d
$function$;
revoke all on function security.crawl_cooldown_refusal_v1(uuid) from public,anon,authenticated,service_role;
comment on function security.crawl_cooldown_refusal_v1(uuid) is
  'CF-247 PR-C C2: the refusal reason for a whole-site crawl of a provider crawled within firecrawl.central_refresh_days (null when none; 0 days turns the check off).';

do $do$
declare
  e record; v_def text;
  v_old constant text := $o$  v_why := case when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'
$o$;
  v_new constant text := $n$  v_why := case when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'
                when security.crawl_cooldown_refusal_v1(p_provider) is not null then security.crawl_cooldown_refusal_v1(p_provider)  -- PR-C C2
$n$;
begin
  for e in select * from (values
    ('security.ondemand_crawl_start_v1(uuid,text,text)', 'e70fc28d0211458ab772706a878c55cf'),
    ('security.ondemand_discovery_crawl_v2(uuid,text,text[],text,text,integer)', 'e4a1e2c2e719fc13f5b8e679b60a1af5')
  ) x(sig, md)
  loop
    if (select md5(prosrc) from pg_proc where oid = e.sig::regprocedure) <> e.md then
      raise exception 'C2: % is not the expected live body', e.sig;
    end if;
    v_def := pg_get_functiondef(e.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
      raise exception 'C2: the edit point of % is not found exactly once', e.sig;
    end if;
    execute replace(v_def, v_old, v_new);
    if position('security.crawl_cooldown_refusal_v1(p_provider)' in (select prosrc from pg_proc where oid = e.sig::regprocedure)) = 0 then
      raise exception 'C2: edit not applied to %', e.sig;
    end if;
  end loop;
end
$do$;

update pipeline.platform_toolset_settings s
   set used_by = s.used_by || '; security.crawl_cooldown_refusal_v1 (whole-site crawl cooldown: ondemand_crawl_start_v1, ondemand_discovery_crawl_v2; PR-C C2)'
 where s.toolset_key = 'firecrawl' and s.key = 'central_refresh_days' and position('crawl_cooldown_refusal_v1' in coalesce(s.used_by, '')) = 0;
