-- CF-247 s1647 (S2-Build, 5 Dec 2026; COORD-20261205-165 (3)): a page capture's refusal keeps its reason.
--   Issue: four JCU page captures (70cd8230, 3c632aeb, 9d1c18b0, dfed758d) failed with pages_refused 1 and no reason. Firecrawl read every page (HTTP
--   200, outcome read); edge ondemand-crawl then refused each as FIRECRAWL_NOT_READABLE_200, most likely because its challenge pattern matched the word
--   captcha on ordinary pages with a reCAPTCHA form. Its failure path settled the crawl but never recorded why.
--   (a) New public.svc_ondemand_crawl_reason_v1(p_crawl, p_code): the refusal's reason is written to the crawl's refused column (the first reason
--       is kept). Edge ondemand-crawl v1.2.0 calls it on every refusal after the finish.
--   (b) Edge ondemand-crawl v1.2.0 (deploys on merge): challenge pages are told apart from pages with a captcha form (page.ts challengeMarker: a
--       challenge title always; a platform marker or the word captcha only on a page with almost no visible text), and each reason names what
--       failed (DIRECT_HTTP_n, DIRECT_CHALLENGE:<marker>, FIRECRAWL_NOT_ACCEPTED_n, FIRECRAWL_EMPTY, FIRECRAWL_CHALLENGE:<marker>), the direct
--       read's reason first. A challenge is still refused, never bypassed.
-- Replaces: nothing (svc_ondemand_crawl_finish_v1 and svc_ondemand_crawl_started_v1 are unchanged).
-- Retires: a refusal with no reason on the crawl.
-- No table, setting or cron. Nothing dropped or deleted. Consumer APIs untouched.

create or replace function public.svc_ondemand_crawl_reason_v1(p_crawl uuid, p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  update pipeline.ondemand_crawls set refused = left(btrim(p_code), 200) where id = p_crawl and refused is null and coalesce(btrim(p_code), '') <> '';
  get diagnostics n = row_count;
  return jsonb_build_object('ok', true, 'recorded', n = 1);
end $function$;
comment on function public.svc_ondemand_crawl_reason_v1(uuid, text) is
  'CF-247 s1647: keeps a page capture''s refusal reason on its crawl (refused column, first reason kept); called by edge ondemand-crawl v1.2.0';
revoke all on function public.svc_ondemand_crawl_reason_v1(uuid, text) from public, anon, authenticated;
grant execute on function public.svc_ondemand_crawl_reason_v1(uuid, text) to service_role;
