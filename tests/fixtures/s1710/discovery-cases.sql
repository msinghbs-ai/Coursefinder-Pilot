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

-- The rolled-back workflow uses the normal dispatcher. pg_net requests remain in this transaction's queue.
do $stage$
declare provider uuid; test_run uuid; a pipeline.website_discovery_attempts; first_ticket uuid; result jsonb; evidence uuid;
begin
 select p.id into strict provider from catalogue.providers p where nullif(btrim(p.website),'') is null
   and not exists(select from pipeline.university_runs r where r.provider_id=p.id and r.ended_at is null) order by p.id limit 1;
 insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,stage_seq)
 values(provider,'on_demand','D67 rollback stage','university.standard',2,1) returning id into test_run;
 result:=security.workflow_advance_v1(test_run);
 select x.* into strict a from pipeline.website_discovery_attempts x where x.run_id=test_run;
 first_ticket:=a.registry_ticket;
 if a.registry_dispatches<>1 or first_ticket is null or public.svc_website_registry_input_v1(a.id,first_ticket) is null then raise exception 'First registry dispatch failed %',result; end if;
 perform security.website_discover_stage_v1(test_run,'website_discover','{}');
 if (select registry_dispatches from pipeline.website_discovery_attempts where id=a.id)<>1 then raise exception 'Live lease dispatched twice'; end if;
 update pipeline.website_discovery_attempts set registry_due=now()-interval '1 minute' where id=a.id;
 perform security.website_discover_stage_v1(test_run,'website_discover','{}');
 select x.* into strict a from pipeline.website_discovery_attempts x where x.id=a.id;
 if first_ticket=a.registry_ticket or a.registry_dispatches<>2 or public.svc_website_registry_input_v1(a.id,first_ticket) is not null then raise exception 'Expired lease was not fenced'; end if;
 if public.svc_website_registry_complete_v1(a.id,a.registry_ticket) then raise exception 'Unretained register response completed the step'; end if;
 select id into strict evidence from pipeline.evidence_artifacts where storage_path is not null limit 1;
 insert into pipeline.website_registry_reads values(a.id,'ror','https://api.ror.org/v2/organizations?affiliation=fixture',repeat('1',64),evidence,now());
 if public.svc_website_registry_complete_v1(a.id,first_ticket) or not public.svc_website_registry_complete_v1(a.id,a.registry_ticket) then raise exception 'Current completion or stale ticket fence failed'; end if;
 if public.svc_website_registry_complete_v1(a.id,a.registry_ticket) then raise exception 'Duplicate completion'; end if;
 insert into pipeline.website_discovery_signals(attempt_id,host,signal,authority,evidence_id,detail)
 values(a.id,'example.edu.au','candidate','wikidata',evidence,'{}');
 if security.website_queue_checks_v1(a.id)<>1 or security.website_queue_checks_v1(a.id)<>0 then raise exception 'Duplicate or missing candidate check'; end if;
 declare ck uuid; ctx jsonb; saved uuid; digest text:=repeat('d',64); begin
   select c.check_id into strict ck from pipeline.website_candidate_checks c join pipeline.provider_website_checks p on p.id=c.check_id
     where c.attempt_id=a.id and p.action='check' and p.requested_by=a.id;
   ctx:=public.svc_website_check_context_v1(array[ck])->ck::text;
   if ctx->>'host' is distinct from 'example.edu.au' or ctx->>'provider' is distinct from provider::text then raise exception 'Missing provider-bound check context %',ctx; end if;
   begin
     perform public.svc_website_check_capture_v1(ck,'https://example.edu.au/',digest,12,'{}');
     raise exception 'Unexpected unretained check';
   exception when others then if sqlerrm<>'Missing candidate evidence' then raise; end if; end;
   insert into storage.objects(bucket_id,name,metadata) values('evidence','layer2/website-discovery/'||provider||'/'||digest||'.html','{"size":12}');
   saved:=public.svc_website_check_capture_v1(ck,'https://www.example.edu.au/',digest,12,'{"printed_identifier":true}');
   if public.svc_website_check_capture_v1(ck,'https://www.example.edu.au/',digest,12,'{"printed_identifier":true}') is distinct from saved
     or not exists(select from pipeline.website_discovery_signals where attempt_id=a.id and signal='printed_identifier' and evidence_id=saved) then raise exception 'Candidate receipt was not retained once'; end if;
   if security.website_accept_v1(a.id) then raise exception 'Adopted without completing the candidate check'; end if;
   perform public.svc_provider_website_check_record(ck,'{"answers":true,"third_party":false,"cricos_on_site":true}');
   if not security.website_accept_v1(a.id) or not security.website_accept_v1(a.id) then raise exception 'Completed unconflicted retained proof was not accepted idempotently'; end if;
   if not exists(select from pipeline.website_discovery_attempts d join catalogue.providers p on p.id=d.provider_id
     join pipeline.uni_adapter_mapping_versions m on m.provider_id=p.id and m.version=(d.decision->>'draft')::int
     where d.id=a.id and d.state='accepted' and p.website='https://example.edu.au/' and m.state='draft'
       and m.mapping->'sources' @> '[{"class":"website","url":"https://example.edu.au/"}]'::jsonb)
   then raise exception 'Website, draft or decision evidence missing'; end if;
 end;
 if not exists(select from pipeline.workflow_stages where template_key='university.standard' and version=1 and seq=1 and engine_kind is null) then raise exception 'Existing run lost the pinned template'; end if;
end $stage$;

-- A real retained provider/course/URL match reaches the proposal path.
do $course$
declare provider uuid; candidate_host text; attempt uuid; proof uuid;
begin
 select p.provider_id,security.site_host_v1(e.source_url),e.id into strict provider,candidate_host,proof
 from pipeline.coverage_course_pages p join catalogue.courses c on c.id=p.course_id and c.provider_id=p.provider_id and c.lifecycle_status='active'
 join pipeline.evidence_artifacts e on e.id=p.evidence_id and e.entity_id=p.course_id
 where p.identity_basis='exact_title' and p.read_status='read' and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
   and p.url=e.source_url and e.source_url ~ '^https://[a-zA-Z0-9.-]+/[A-Za-z0-9_-]+/' and not security.third_party_host_v1(e.source_url)
   and not exists(select from pipeline.website_discovery_attempts a where a.provider_id=p.provider_id) limit 1;
 insert into pipeline.website_discovery_attempts(provider_id,rule_version) values(provider,1) returning id into attempt;
 perform security.website_course_signals_v1(attempt);
 if not exists(select from pipeline.website_discovery_signals where attempt_id=attempt and host=candidate_host and signal='course_proof' and evidence_id=proof) then raise exception 'Exact governed course evidence missing'; end if;
 if exists(select from pipeline.website_discovery_signals where attempt_id=attempt and detail->>'basis' not in ('exact_title','cricos_code','nzqa_code')) then raise exception 'Weak reader identity supplied hard proof'; end if;
end $course$;

do $national$
declare p uuid; a uuid; ticket uuid:=gen_random_uuid(); f jsonb;
begin
 select r.provider_id into strict p from catalogue.provider_registrations r
 where r.registration_scheme='cricos' and r.status='active' and jsonb_array_length(security.website_register_files_v1(r.provider_id))>0
 and not exists(select from pipeline.website_discovery_attempts d where d.provider_id=r.provider_id) limit 1;
 f:=security.website_register_files_v1(p)->0;
 insert into pipeline.website_discovery_attempts(provider_id,rule_version,registry_ticket,registry_due)
 values(p,1,ticket,now()+interval '1 minute') returning id into a;
 begin
   perform public.svc_website_register_host_v1(a,ticket,(f->>'id')::uuid,f->>'scheme','wrong-code','https://example.edu.au/');
   raise exception 'Wrong provider register identity accepted';
 exception when others then if sqlerrm<>'Register proof is outside this provider' then raise; end if; end;
 if not public.svc_website_register_host_v1(a,ticket,(f->>'id')::uuid,f->>'scheme',f->>'code','https://example.edu.au/') then raise exception 'Exact register binding absent'; end if;
 if not exists(select from pipeline.website_discovery_signals where attempt_id=a and evidence_id=(f->>'id')::uuid and signal='register_host' and authority='register:cricos') then raise exception 'Register provenance missing'; end if;
end $national$;
