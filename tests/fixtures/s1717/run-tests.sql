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
