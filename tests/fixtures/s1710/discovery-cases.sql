-- Rollback-only. Confirm the two affected providers yield the literal configured URLs and independent authorities decide each host once.
do $cases$
declare provider uuid; path text; evidence uuid; registry_evidence uuid; attempt uuid; decision jsonb; weights jsonb:='{"name":3,"contact":3,"https_redirect":1}';
begin
 for provider,path in select p.id,source->>'url' from catalogue.providers p cross join lateral (
   select mapping from pipeline.uni_adapter_mapping_versions where provider_id=p.id and state<>'retired' order by version desc limit 1) v
   cross join lateral jsonb_array_elements(v.mapping->'sources') source where source->>'class'='course_directory'
   and p.canonical_name in ('Adelaide University','The University of Queensland') loop
   if security.provider_crawl_root_v1(provider) is distinct from path then raise exception 'Expected adapter course directory %',path; end if;
 end loop;
 select e.id,e.entity_id into strict evidence,provider from pipeline.evidence_artifacts e join catalogue.providers p on p.id=e.entity_id where e.storage_path is not null order by e.created_at desc limit 1;
 select e.id into strict registry_evidence from pipeline.evidence_artifacts e where e.id<>evidence and e.storage_path is not null order by e.created_at desc limit 1;
 insert into pipeline.website_discovery_attempts(provider_id,rule_version) values(provider,1) returning id into attempt;
 insert into pipeline.website_discovery_signals values(attempt,'provider.example','name','institution',evidence,'{}'),(attempt,'provider.example','contact','institution',evidence,'{}');
 decision:=security.website_signal_decision_v1(attempt,weights,5);
 if decision->>'outcome'<>'collect_more' then raise exception 'Two observations on one institution page qualified'; end if;
 insert into pipeline.website_discovery_signals values(attempt,'provider.example','register_host','national_register',evidence,'{}');
 if security.website_signal_decision_v1(attempt,weights,5)->>'outcome' is distinct from 'collect_more' then raise exception 'Re-labelling the same retained artifact supplied a second authority'; end if;
 insert into pipeline.website_discovery_signals values(attempt,'provider.example','register_host','national_register',registry_evidence,'{}');
 if security.website_signal_decision_v1(attempt,weights,5)->>'host' is distinct from 'provider.example' then raise exception 'Two-source agreement absent'; end if;
 insert into pipeline.website_discovery_signals values(attempt,'other.example','printed_identifier','official_site',evidence,'{}');
 if security.website_signal_decision_v1(attempt,weights,5)->>'host' is distinct from 'other.example' then raise exception 'An unconflicted hard signal must take priority'; end if;
 insert into pipeline.website_discovery_signals values(attempt,'provider.example','course_proof','course_map',evidence,'{}');
 if security.website_signal_decision_v1(attempt,weights,5)->>'reason' is distinct from 'conflicting_hosts' then raise exception 'Hard conflicts must continue discovery'; end if;
 insert into pipeline.website_discovery_signals values(attempt,'other.example','directory','directory_register',evidence,'{}');
 if security.website_signal_decision_v1(attempt,weights,5)->>'host' is distinct from 'provider.example' then raise exception 'Directory veto absent'; end if;
end $cases$;
