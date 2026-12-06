do $case$
declare ticket uuid:=gen_random_uuid(); ans jsonb; n int; u pipeline.university_runs; members int; i int;
begin
 if (select count(*) from pipeline.workflow_stages where template_key='provider.small' and version=1 and is_on)<>9
 or not exists(select from pipeline.rollup_targets r join pipeline.automation_catalogue a on a.jobname=r.target_code where r.target_code='small-provider-start' and r.enabled)
 then raise exception 'Template or job registration missing'; end if;
 if exists(select from pipeline.small_provider_runtime where confirmed_at is not null) then raise exception 'Worker started already confirmed'; end if;
 update pipeline.small_provider_runtime set pending=ticket,sent_at=now();
 if security.small_provider_start_v1()<>0 or public.svc_small_provider_runtime_v1('ondemand-crawl-v1.7.0',gen_random_uuid()) then raise exception 'Unconfirmed worker admitted providers'; end if;
 if not public.svc_small_provider_runtime_v1('ondemand-crawl-v1.7.0',ticket) or public.svc_small_provider_runtime_v1('ondemand-crawl-v1.7.0',ticket) then raise exception 'Worker receipt not single-use'; end if;
 if security.small_provider_start_v1()<>0 or not public.svc_small_provider_runtime_v1('provider-small-quotes-v1',ticket) then raise exception 'Pinned gateway version handshake missing'; end if;
 n:=security.small_provider_start_v1();
 if n<=0 or n>security.pipeline_num_v1('provider.small_parallel',8)::int or security.small_provider_start_v1()<>0 then raise exception 'Unexpected first cohort size/retry %',n; end if;
 if exists(select from pipeline.small_provider_runs s where not security.small_provider_eligible_v1(s.provider_id)) then raise exception 'Unscoped member enrolled'; end if;
 select a.* into strict u from pipeline.university_runs a join pipeline.small_provider_runs s on s.run_id=a.id where a.reason='COORD-282 provider scope' order by s.courses_at_start,s.provider_id limit 1;
 select count(*) into members from catalogue.courses where provider_id=u.provider_id and lifecycle_status='active';
 if (select count(*) from pipeline.small_provider_course_dispositions where run_id=u.id)<>members*4 then raise exception 'Incomplete cohort coverage'; end if;
 -- This retained-source fixture has no stored work items; run the standard dispatcher
 -- from admission. The acquisition and proof-bearing writes have separate cases.
 update pipeline.university_runs set stage_seq=6 where id=u.id;
 ans:=security.workflow_advance_v1(u.id);
 if ans#>>'{answer,status}' is distinct from 'done' then raise exception 'Empty admission failed %',ans; end if;
 update pipeline.university_runs set stage_state=jsonb_set(stage_state,'{d57_receipts}','[123]') where id=u.id;
 if security.small_provider_validate_v1(u.id,'small_provider_validate','{}')->>'reason' is distinct from 'D57_EXACT_BATCH_REQUIRED' then raise exception 'Accepted unrelated receipt'; end if;
 update pipeline.university_runs set stage_state=jsonb_set(stage_state,'{d57_receipts}','[]') where id=u.id;
 for i in 7..9 loop
    ans:=security.workflow_advance_v1(u.id);
    if ans#>>'{answer,status}' is distinct from 'done' then raise exception 'Stage % failed %',i,ans; end if;
 end loop;
 ans:=security.workflow_advance_v1(u.id);
 if ans->>'state' is distinct from 'done' or not exists(select from pipeline.university_runs where id=u.id and ended_at is not null and report?'steps')
 or exists(select from pipeline.small_provider_course_dispositions where run_id=u.id and (disposition in ('showing','pending') or reason is null))
 or exists(select from pipeline.small_provider_publications where run_id=u.id) then raise exception 'Empty report claimed a gain or left a blank'; end if;
end $case$;
