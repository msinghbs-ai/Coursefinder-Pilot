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
