-- CF-247 s1714. Behavioural rollback on the normal workflow advance path.
do $case$
declare r pipeline.university_runs; n int; retained int; out jsonb; observed jsonb;
begin
 select * into strict r from pipeline.university_runs where left(id::text,8)='7698d644';
 if r.next_at is null then raise exception 'Matching held run was not scheduled'; end if;
 select count(*) into n from pipeline.university_fetch_plans where provider_id=r.provider_id and state='planned' and crawl_id is null and url like 'http://%';
 select count(*) into retained from pipeline.university_fetch_plans where provider_id=r.provider_id and state='stored';
 if n<1 or retained<1 then raise exception 'The UQ College regression fixture has changed'; end if;
 out:=security.workflow_advance_v1(r.id);
 if out#>>'{answer,status}' is distinct from 'done' or (out#>>'{answer,n_held}')::int is distinct from n then raise exception 'Scoped refusals not reported %',out; end if;
 select detail into strict observed from pipeline.university_run_steps where run_id=r.id and step='fetch' order by id desc limit 1;
 if (select count(*) from pipeline.university_fetch_plans where provider_id=r.provider_id and state='failed' and fetch_refusal='FETCH_URL_NOT_HTTPS_OR_MALFORMED' and crawl_id is null)<>n
 or (select count(*) from pipeline.university_fetch_plans where provider_id=r.provider_id and state='stored')<>retained
 or not exists(select from pipeline.university_runs where id=r.id and stage_seq>r.stage_seq and next_at is not null) then raise exception 'Fetch did not preserve retained evidence and advance'; end if;
end $case$;
