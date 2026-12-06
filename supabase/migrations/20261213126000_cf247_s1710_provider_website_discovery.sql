-- CF-247 s1710, D67. Resolve crawl transport addresses from provider sources.
-- Replaces: security.ondemand_crawl_start_v1(uuid,text,text).
-- Retires: deriving a transport address from a course-matching regular expression.
do $pre$ begin
 if md5(pg_get_functiondef('security.ondemand_crawl_start_v1(uuid,text,text)'::regprocedure)) is distinct from '0aa07e11ef14027b3f8330daa458639f'
 then raise exception 'D67 crawl predecessor changed'; end if;
end $pre$;

create function security.provider_crawl_root_v1(p_provider uuid) returns text language sql stable security definer set search_path='' as $fn$
 with latest as (
   select mapping from pipeline.uni_adapter_mapping_versions where provider_id=p_provider and state<>'retired'
   order by version desc limit 1
 ), candidates as (
   select case s->>'class' when 'course_directory' then 1 else 2 end priority,ord,
     split_part(btrim(s->>'url'),'#',1) url from latest
   cross join lateral jsonb_array_elements(case when jsonb_typeof(mapping->'sources')='array' then mapping->'sources' else '[]' end)
     with ordinality source(s,ord) where s->>'class' in ('course_directory','website')
   union all select 3,0,split_part(btrim(website),'#',1) from catalogue.providers where id=p_provider
 )
 select url from candidates where url ~ '^https://[a-zA-Z0-9.-]+([/?][^[:space:][:cntrl:]]*)?$'
   and position(chr(92) in url)=0 and security.provider_page_host_v1(p_provider,url)='own'
 order by priority,ord limit 1;
$fn$;
revoke all on function security.provider_crawl_root_v1(uuid) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION security.ondemand_crawl_start_v1(p_provider uuid, p_reason text, p_via text DEFAULT 'claude_session'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v pipeline.uni_adapter_mapping_versions%rowtype; v_id uuid := gen_random_uuid(); v_n int; v_limit int; v_paths text[]; v_req jsonb; v_res jsonb; v_root text; v_why text;
        v_open_via text := case when p_via in ('claude_session', 'admin_screen', 'fi', 'aer', 'desc', 's1') then p_via else 'claude_session' end;  -- D24: the request table allows these two
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into v from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.state in ('qualified', 'active') order by x.version desc limit 1;
  v_root := security.provider_crawl_root_v1(p_provider);
  if v.provider_id is null and v_root is not null then
    return security.ondemand_discovery_crawl_v1(p_provider, v_root, '{}'::text[], p_reason, p_via);
  end if;
  select count(*) into v_n from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active';
  v_limit := case when v_n = 0 then security.pipeline_num_v1('ondemand.crawl_first_pages', 200)::int
                  else ceil(v_n * security.pipeline_num_v1('ondemand.crawl_limit_factor', 1.3))::int end;
  -- Firecrawl starts at the declared source URL. The mapping can narrow the path only.
  if jsonb_typeof(v.mapping#>'{discovery,include_paths}')='array' then
    v_paths:=array(select distinct path from jsonb_array_elements_text(v.mapping#>'{discovery,include_paths}') path
      where path ~ '^/[A-Za-z0-9/_.-]*$' order by path);
  end if;
  if coalesce(cardinality(v_paths),0)=0 then
    v_paths:=array[coalesce(substring(substring(regexp_replace(v.mapping->>'url_pattern','^\^?https?://','')
      from '^[^/]*(/[A-Za-z0-9_/-]*)') from '^(.*/)'),'/')];
  end if;
  v_why := case when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'
                when v.provider_id is null then 'no qualified mapping'
                when v_root is null then 'no owned crawl source'
                when v_limit < 1 then 'no active courses' end;
  if v_why is null then
    v_req := security.on_demand_open_v1(v_open_via, btrim(p_reason), array[p_provider], jsonb_build_object('credit_cap', v_limit, 'crawl', v_id), null, array['firecrawl']);
    v_res := security.spend_reserve_v1('ondemand-crawl:' || v_id::text, v_limit, 'ondemand_crawl', p_provider, v_root, (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text);
    if not coalesce((v_res->>'reserved')::boolean, false) then v_why := 'spend ' || coalesce(v_res->>'refusal', 'refused'); perform security.on_demand_close_v1((v_req->>'id')::uuid); end if;
  end if;
  insert into pipeline.ondemand_crawls (id, provider_id, mapping_version, request_id, reservation_key, include_paths, page_limit, state, refused, reason, requested_via, finished_at)
  values (v_id, p_provider, coalesce(v.version, 0), (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text, v_paths, greatest(v_limit, 1),
          case when v_why is null then 'starting' else 'refused' end, v_why, btrim(p_reason), coalesce(p_via, 'claude_session'), case when v_why is not null then now() end);
  if v_why is not null then return jsonb_build_object('crawl_id', v_id, 'state', 'refused', 'refused', v_why); end if;
  perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'start', 'crawl_id', v_id, 'provider_id', p_provider, 'url', v_root, 'include_paths', to_jsonb(v_paths), 'limit', v_limit));
  return jsonb_build_object('crawl_id', v_id, 'state', 'starting', 'url', v_root, 'include_paths', to_jsonb(v_paths), 'limit', v_limit, 'reserved', v_limit);
end $function$;
