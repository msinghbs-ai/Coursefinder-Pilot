-- CF-247 s1689. D60 reader requalification and verified evidence for C79, C83, FIB-028 and FIB-037.
-- Replaces: security.uni_adapter_mapping_check_v1(jsonb).
-- Retires: nothing.
do $pre$
declare old text:=pg_get_functiondef('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure);
        clause text:=$needle$if coalesce(x->>'source', '') not in ('text', 'url', 'page_label') then v_err := v_err || 'year_context: source is text, url or page_label'::text;$needle$;
begin
  if md5(old)<>'b47580e1168088a4cecbb2754b935605' or position(clause in old)=0 then raise exception 's1689 mapping validator baseline changed'; end if;
  execute replace(old,clause,$new$if coalesce(x->>'source','') not in ('text','url','page_label','site_page') then v_err:=v_err || 'year_context: unknown source'::text;
        elsif x->>'source'='site_page' and (coalesce(x->>'evidence_id','') !~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
          or coalesce(x->>'sha256','') !~ '^[a-f0-9]{64}$' or length(btrim(coalesce(x->>'quote',''))) = 0)
          then v_err:=v_err || 'site_page requires stored evidence ID, sha256 and exact printed fee-year context'::text;$new$);
end $pre$;

-- The nonce-authenticated dispatcher supplies the provider and mapping for each owned item. It requests one bundle per provider.
create function public.svc_reader_provider_context_v1(p_provider uuid,p_mapping jsonb) returns jsonb
language sql stable security definer set search_path='' as $fn$
  with hosts as (select security.provider_hosts_v1(p_provider) as names), proofs as (
    select distinct jsonb_build_object('evidence_id',e.id,'sha256',e.content_hash,'source_url',e.source_url,'quote',spec->>'quote') proof
    from hosts cross join lateral jsonb_array_elements(case when jsonb_typeof(p_mapping->'year_context')='array' then p_mapping->'year_context' else '[]'::jsonb end) spec
    join pipeline.evidence_artifacts e on e.id=case when spec->>'evidence_id' ~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' then (spec->>'evidence_id')::uuid end
    cross join lateral (select lower(substring(e.source_url from '^https?://([a-zA-Z0-9.-]+)(?::[0-9]+)?(?:/|[?#]|$)')) name) host
    where spec->>'source'='site_page' and e.storage_path is not null and e.content_hash=spec->>'sha256'
      and pipeline.evidence_provider_v1(e.entity_id,e.metadata,e.id)=p_provider and exists(select from unnest(hosts.names) h where host.name=h or host.name like '%.'||h)
      and nullif(btrim(spec->>'quote'),'') is not null and exists(select from pipeline.reader_job_results rr where rr.evidence_id=e.id and rr.evidence_sha256=e.content_hash
        and rr.route='page_text_v1' and rr.status='ok' and strpos(rr.output->>'text',spec->>'quote')>0))
  select jsonb_build_object('provider_hosts',to_jsonb(h.names),'site_years',coalesce((select jsonb_agg(proof) from proofs),'[]')) from hosts h;
$fn$;
revoke all on function public.svc_reader_provider_context_v1(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.svc_reader_provider_context_v1(uuid,jsonb) to service_role;
insert into pipeline.release_records(release,migration_version,functions)
select 's1689','20261213121000',jsonb_object_agg(s,md5(pg_get_functiondef(s::regprocedure))) from unnest(array[
 'security.uni_adapter_mapping_check_v1(jsonb)','public.svc_reader_provider_context_v1(uuid,jsonb)']) s;
