-- Rolled-back workflow fixture. Exercise deterministic planning and refusal paths without an Admin identity or a paid request.
do $cases$
declare s record; g bigint; ep pipeline.engine_pilots; answer jsonb; original jsonb; terminal boolean:=false; ticket uuid:=gen_random_uuid(); request_id uuid:=gen_random_uuid();
begin
  select * into strict s from pipeline.engine_gap_inputs where kind='bound_link_outside_url_pattern' order by observed_at desc limit 1;
  g:=security.engine_gap_open_v1(s.kind,s.scope,s.key,s.provider,s.module,s.evidence,s.source,s.source_key);
  perform security.engine_pilot_start_v1();
  select * into strict ep from pipeline.engine_pilots where gap_id=g;
  answer:=security.workflow_advance_v1(ep.plan_run);
  select * into strict ep from pipeline.engine_pilots where gap_id=g;
  if answer->>'stage' is distinct from 'ai_plan' or ep.plan->>'need' is distinct from 'mapping' or ep.actual_plan_usd is distinct from 0
    or ep.planning_request is not null or ep.sandbox_run is not null or ep.proposal_id is null or ep.job_id is null then
    raise exception 'Deterministic planning missed its approval boundary: %',answer; end if;
  if not exists(select from pipeline.ai_improvement_proposals p where p.id=ep.proposal_id and p.status='proposed' and p.acceptance_criteria ? 'pilot_plan')
    or not exists(select from pipeline.admin_jobs j where j.id=ep.job_id and j.state='paused') then raise exception 'Missing proposal record or pending job'; end if;
  if security.engine_plan_valid_v1(ep.plan||'{"acceptance_criteria":{"min_agreement":0.95,"min_coverage":0.9,"untested":true}}') then
    raise exception 'An unenforced criterion was accepted'; end if;
  begin
    perform public.admin_engine_pilot_review_v1(ep.job_id,'approved',ep.plan,'Rollback must refuse');
    raise exception 'Unsigned approval was accepted';
  exception when insufficient_privilege then null; end;
  begin
    update pipeline.admin_jobs set state='queued' where id=ep.job_id;
  exception when others then if sqlerrm<>'Use the signed engine pilot review' then raise; end if; terminal:=true; end;
  if not terminal then raise exception 'Generic job resume bypassed pilot review'; end if;
  if security.engine_pilot_adopt_v1()->>'adopted'<>'0' then raise exception 'A pending plan was adopted'; end if;
  -- The ordinary read stage cannot create a controller cycle on a general sandbox run.
  update pipeline.university_runs set template_key='university.standard',stage_seq=(select min(seq) from pipeline.workflow_stages where template_key='university.standard' and stage_kind='read'),next_at=now(),lease_until=null where id=ep.plan_run;
  answer:=security.workflow_advance_v1(ep.plan_run);
  if answer#>>'{answer,reason}' is distinct from 'Sandbox stage has no isolated handler' then raise exception 'Sandbox reached ordinary catalogue path: %',answer; end if;
  -- A paid request can consume its pending ticket once and only while the gap is open.
  update pipeline.engine_pilots set planning_request=request_id, ticket_hash=sha256(convert_to(ticket::text,'UTF8')),
    plan_cap_usd=0.01,plan_sent_at=now()-interval '6 minutes',plan=null where id=ep.id;
  update pipeline.gap_register set state='open' where id=g;
  if public.engine_pilot_gateway_claim_v1(request_id,ticket) is not null then raise exception 'Expired ticket accepted'; end if;
  update pipeline.engine_pilots set plan_sent_at=now() where id=ep.id;
  if public.engine_pilot_gateway_claim_v1(request_id,gen_random_uuid()) is not null then raise exception 'Unmatched ticket accepted'; end if;
  if public.engine_pilot_gateway_claim_v1(request_id,ticket)->>'id' is distinct from request_id::text then raise exception 'Pending ticket rejected'; end if;
  if public.engine_pilot_gateway_claim_v1(request_id,ticket) is not null then raise exception 'Ticket replay accepted'; end if;
end $cases$;
