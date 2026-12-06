do $case$
declare uni uuid; small uuid;
begin
 select p.id into strict uni from catalogue.providers p join ref.provider_types t on t.id=p.provider_type_id and t.code='university' limit 1;
 if security.small_provider_eligible_v1(uni) or exists(select from security.small_provider_pages_v1(uni)) then raise exception 'University entered Stream B'; end if;
 select p.id into strict small from catalogue.providers p join ref.countries c on c.id=p.country_id and c.iso_alpha2='AU'
 join ref.provider_types t on t.id=p.provider_type_id and t.code not in ('university','university_college')
 join pipeline.provider_fact_sources s on s.provider_id=p.id where security.small_provider_eligible_v1(p.id)
 and security.provider_page_host_v1(p.id,s.url)='own' and s.url like 'https://%' and s.kind='intake_calendar' limit 1;
 if not exists(select from security.small_provider_pages_v1(small) where class_key='intake_calendar') then raise exception 'Stored source inventory missing'; end if;
 if exists(select from security.small_provider_pages_v1(small) where security.provider_page_host_v1(small,url) is distinct from 'own') then raise exception 'Off-host source accepted'; end if;
end $case$;

-- Exercise the real runner on retained maps without dispatching a paid request.
do $route$ declare p uuid; w uuid; m uuid; a jsonb;
begin
 select y.id into strict p from catalogue.providers y where nullif(btrim(y.website),'') is not null and
    security.small_provider_eligible_v1(y.id) and security.provider_page_host_v1(y.id,y.website)='own' limit 1;
 -- No scoped provider had a completed site map in the 6 December live read. Seed only the map receipt in this rollback.
 insert into pipeline.university_site_maps(provider_id,root_url,state,reason,credits,finished_at)
 select y.id,y.website,'done','Stream B rollback map receipt',0,now() from catalogue.providers y where y.id=p returning id into m;
 insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id,stage_seq)
 values(p,'scheduled','Stream B rollback','provider.small',1,'source',p,1) returning id into w;
 insert into pipeline.small_provider_runs(run_id,provider_id,courses_at_start,map_id) values(w,p,1,m);
 if security.small_provider_site_v1(w,'small_provider_website','{}')->>'status' is distinct from 'done' then raise exception 'Stored website not reused'; end if;
 a:=security.small_provider_site_v1(w,'small_provider_map','{}');
 if a->>'status' is distinct from 'done' or a#>>'{detail,map}' is distinct from m::text then raise exception 'Retained map provenance lost %',a; end if;
 update pipeline.university_runs set sandbox=true where id=w;
 if security.small_provider_site_v1(w,'small_provider_map','{}')->>'reason' is distinct from 'PROVIDER_SMALL_OUT_OF_SCOPE' then raise exception 'Sandbox map escaped scope'; end if;
end $route$;
