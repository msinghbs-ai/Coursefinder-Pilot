-- CF-247 s1675 (S2-Build, 6 Dec 2026; COORD-20261206-208, -209; ENG-012): shared addresses count for every course; a redirect on the provider's own
--   hosts is followed; a sample_only pass needs enough pages.
--   (a) COORD-208: an address bound to two or more linked courses was planned once (one plan row per address) and counted for one course only
--       (Monash 17). security.university_run_plan_gate_v1 now counts a linked course as planned when its own bound address is in the plan, whichever
--       course the plan row names.
--   (b) ENG-012 (CSU): a capture refused REDIRECTED now records the target (refused 'REDIRECTED: <address>'), and follows it when the target is an
--       https address on one of security.provider_hosts_v1: security.ondemand_page_capture_v1 passes the provider's hosts to edge ondemand-crawl
--       (v1.5.0), which records the target (public.svc_ondemand_crawl_redirect_v1, new column ondemand_crawls.redirected_to) and stores the page at
--       the final address; public.svc_ondemand_crawl_page_v1 accepts the recorded target. The English check (D41) applies to the final page.
--   (c) COORD-209 (FI's lesson): a sample_only pass is not counted when the job's sampled pages are fewer than the smaller of
--       mapping.qualify_sample_pages and the pages security.mapping_qualify_pages_v2 lists for the version; the result says sample_too_small.
-- Replaces: security.university_run_plan_gate_v1 (md5 2c0cc8c5…), security.ondemand_page_capture_v1 (md5 a19c81aa…),
--   public.svc_ondemand_crawl_page_v1 (md5 221f9e75…), security.uni_adapter_mapping_qualify_v2 (md5 9b0b2c62…), in place: exact replacements.
-- Retires: a shared bound address counted for one course; a redirect on the provider's own host refused without its target.
-- One new column and function; edge ondemand-crawl v1.5.0. No table, setting or cron. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.university_run_plan_gate_v1(uuid)'::regprocedure)) not like '2c0cc8c5%' then raise exception 's1675 pre-check: gate'; end if;
  if md5(pg_get_functiondef('security.ondemand_page_capture_v1(uuid,text,text,text,text)'::regprocedure)) not like 'a19c81aa%' then raise exception 's1675 pre-check: capture'; end if;
  if md5(pg_get_functiondef('public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure)) not like '221f9e75%' then raise exception 's1675 pre-check: crawl page'; end if;
  if md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)) not like '9b0b2c62%' then raise exception 's1675 pre-check: qualify_v2'; end if;
end $pre$;

alter table pipeline.ondemand_crawls add column if not exists redirected_to text;
comment on column pipeline.ondemand_crawls.redirected_to is 'CF-247 s1675 (ENG-012): the final address a page capture followed, on one of the provider''s own hosts';

do $g$
declare d text := pg_get_functiondef('security.university_run_plan_gate_v1(uuid)'::regprocedure); o text;
begin
  o := $o$       s as (select l.*, exists (select 1 from pipeline.university_fetch_plans f where f.provider_id = r.provider_id and f.kind = 'course' and f.course_id = l.course_id) planned,$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1675: gate planned test not found once'; end if;
  d := replace(d, o, $n$       s as (select l.*, exists (select 1 from pipeline.university_fetch_plans f where f.provider_id = r.provider_id and f.kind = 'course'
                                    and (f.course_id = l.course_id or lower(f.url) = lower(l.url))) planned,  -- s1675: a shared bound address counts for every course bound to it$n$);
  execute d;
end $g$;

do $c$
declare d text := pg_get_functiondef('security.ondemand_page_capture_v1(uuid,text,text,text,text)'::regprocedure); o text;
begin
  o := $o$jsonb_build_object('action', 'page', 'crawl_id', v_id, 'provider_id', p_provider, 'url', v_url, 'read', p_read)$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1675: capture payload not found once'; end if;
  d := replace(d, o, $n$jsonb_build_object('action', 'page', 'crawl_id', v_id, 'provider_id', p_provider, 'url', v_url, 'read', p_read,
                                                                               'hosts', to_jsonb(security.provider_hosts_v1(p_provider)))$n$);  -- s1675: a redirect on these hosts is followed
  execute d;
end $c$;

do $p$
declare d text := pg_get_functiondef('public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure); o text;
begin
  o := $o$  if r.page_url is not null and p_url is distinct from r.page_url then return jsonb_build_object('ok', false, 'code', 'NOT_THE_REQUESTED_ADDRESS'); end if;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1675: page address test not found once'; end if;
  d := replace(d, o, $n$  if r.page_url is not null and p_url is distinct from r.page_url and p_url is distinct from r.redirected_to then  -- s1675: or the recorded redirect target
    return jsonb_build_object('ok', false, 'code', 'NOT_THE_REQUESTED_ADDRESS');
  end if;$n$);
  execute d;
end $p$;

create or replace function public.svc_ondemand_crawl_redirect_v1(p_crawl uuid, p_target text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r pipeline.ondemand_crawls%rowtype; v_t text := regexp_replace(btrim(coalesce(p_target, '')), '#.*$', ''); v_host text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into r from pipeline.ondemand_crawls c where c.id = p_crawl for update;
  if r.id is null or r.page_url is null then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_CAPTURE'); end if;
  v_host := lower(substring(v_t from '^https://([^/?#:@\s]+)'));
  if v_host is null or length(v_t) > 1000 then return jsonb_build_object('ok', false, 'code', 'NOT_HTTPS'); end if;
  if not exists (select 1 from unnest(security.provider_hosts_v1(r.provider_id)) h where v_host = h or v_host like '%.' || h) then
    return jsonb_build_object('ok', false, 'code', 'NOT_A_PROVIDER_HOST');
  end if;
  update pipeline.ondemand_crawls set redirected_to = v_t where id = p_crawl;
  return jsonb_build_object('ok', true, 'redirected_to', v_t);
end $function$;
comment on function public.svc_ondemand_crawl_redirect_v1(uuid, text) is 'CF-247 s1675 (ENG-012): edge ondemand-crawl records a page capture''s redirect target when it is on one of the provider''s own hosts';
revoke all on function public.svc_ondemand_crawl_redirect_v1(uuid, text) from public, anon, authenticated;
grant execute on function public.svc_ondemand_crawl_redirect_v1(uuid, text) to service_role;

do $q$
declare d text := pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure); o text;
begin
  o := $o$    v_pass := v_int_pass;
  else$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1675: sample pass not found once'; end if;
  d := replace(d, o, $n$    -- s1675 (COORD-209): enough pages: at least the smaller of mapping.qualify_sample_pages and the pages the version's pattern lists
    declare v_need int := security.pipeline_num_v1('mapping.qualify_sample_pages', 20)::int; v_listed int;
    begin
      begin v_listed := (security.mapping_qualify_pages_v2(p_provider, p_version)->>'count')::int; exception when others then v_listed := null; end;
      v_need := least(v_need, coalesce(v_listed, v_need));
      if (r->>'sample_pages')::int < v_need then
        v_int_pass := false;
        r := r || jsonb_build_object('sample_too_small', jsonb_build_object('sample_pages', (r->>'sample_pages')::int, 'needed', v_need, 'pattern_pages', v_listed));
      end if;
    end;
    v_pass := v_int_pass;
  else$n$);
  execute d;
end $q$;
