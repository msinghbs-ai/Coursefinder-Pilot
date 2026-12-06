-- Forced-rollback cases only. No vendor or model call is made.
do $cases$
declare provider uuid; run_id uuid; attempt uuid; rule integer:=security.website_baseline_rule_v1(); evidence uuid;
 clock_date date:=(now() at time zone 'Australia/Sydney')::date; first_id uuid; ticket uuid; out jsonb; count_jobs integer;
begin
 select p.id into strict provider from catalogue.providers p where nullif(btrim(p.website),'') is null
   and not exists(select from pipeline.website_discovery_attempts a where a.provider_id=p.id)
   and not exists(select from pipeline.university_runs u where u.provider_id=p.id and u.ended_at is null) order by p.id limit 1;
 select id into strict evidence from pipeline.evidence_artifacts where storage_path is not null limit 1;
 insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,stage_seq)
 values(provider,'on_demand','Rollback D67 search gates','university.standard',2,1) returning id into run_id;
 insert into pipeline.website_discovery_attempts(provider_id,run_id,rule_version,registry_done_at)
 values(provider,run_id,rule,now()) returning id into attempt;
 perform security.website_search_tick_v1(attempt);
 if (select count(distinct query_text) from pipeline.website_search_reads where attempt_id=attempt)<>2 then raise exception 'The two query forms are not distinct'; end if;
 select id,x.ticket into strict first_id,ticket from pipeline.website_search_reads x where attempt_id=attempt and state='dispatched';
 if public.svc_website_search_claim_v1(first_id,gen_random_uuid(),true) is not null then raise exception 'Wrong ticket reserved spend'; end if;
 if public.svc_website_search_claim_v1(first_id,ticket,false) is not null then raise exception 'Unavailable vendor reserved spend'; end if;
 if not exists(select from pipeline.website_search_reads where id=first_id and state='deferred' and credits=0) then raise exception 'Budget hold not retained'; end if;
 begin
   perform security.website_discovery_stop_v1(run_id,attempt,'D67_EXHAUSTED_TEST',true);
   raise exception 'Missing register and search receipts created an exception';
 exception when others then if sqlerrm<>'D67 exhaustion requested before its evidence was complete' then raise; end if; end;
 insert into pipeline.website_registry_reads(attempt_id,authority,request_url,sha256,evidence_id)
 select attempt,authority,'https://fixture.invalid/'||authority,repeat('a',64),evidence from unnest(array['ror','wikidata','register:cricos']) as authority;
 update pipeline.website_search_reads set state='done',finished_at=now(),evidence_id=evidence where attempt_id=attempt;
 out:=security.website_discovery_stop_v1(run_id,attempt,'D67_EXHAUSTED_CONFLICT',true);
 if out->>'reason' is distinct from 'D67_EXHAUSTED_CONFLICT' then raise exception 'Expected exhaustion evidence'; end if;
 update pipeline.website_discovery_exceptions set digest_date=clock_date-1 where attempt_id=attempt;
 if security.website_exception_digest_v1()<>1 or security.website_exception_digest_v1()<>0 then raise exception 'Daily digest is not idempotent'; end if;
 select count(*) into count_jobs from pipeline.website_exception_digests d join pipeline.admin_jobs j on j.id=d.job_id
 where d.digest_date=clock_date-1 and j.kind='website_exception_digest';
 if count_jobs<>1 then raise exception 'Missing grouped Platform Admin digest'; end if;
end $cases$;
