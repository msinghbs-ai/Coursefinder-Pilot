-- Capture and auth proof in a rolled-back transaction.
do $test$
declare
  current_stamp timestamptz:=date_trunc('hour',now(),'UTC')+interval '40 minutes';
  expected bigint;
  counted bigint;
  snapshot pipeline.brain_streams_hourly;
begin
  select count(*) into expected from catalogue.courses c join catalogue.providers p on p.id=c.provider_id
    join ref.countries k on k.id=p.country_id where c.lifecycle_status='active' and k.iso_alpha2='AU';
  perform security.brain_streams_capture_v1(current_stamp);
  perform security.brain_streams_capture_v1(current_stamp-interval '1 minute');
  select * into strict snapshot from pipeline.brain_streams_hourly
    where hour=date_trunc('hour',current_stamp,'UTC');
  select sum((item->>'courses')::bigint) into counted from jsonb_array_elements(snapshot.types) item;
  if expected=0 or counted is distinct from expected or snapshot.observed_at is distinct from current_stamp
    or jsonb_array_length(snapshot.types)=0
    or exists (
      select from jsonb_array_elements(snapshot.types) t
      where jsonb_typeof(t->'fields') is distinct from 'object'
        or not (t->'fields' ?& array['fees','intakes','entry','links','english','description'])
        or exists(select from jsonb_each_text(t->'fields') f where f.value::bigint not between 0 and (t->>'courses')::bigint)
    ) then raise exception 'Streams snapshot differs from the AU denominator, field bounds or capture order'; end if;

  perform set_config('request.jwt.claim.sub','',true);
  perform set_config('request.jwt.claims','{}',true);
  begin
    perform public.admin_brain_streams_v1();
    raise exception 'Unsigned Streams caller unexpectedly passed';
  exception when insufficient_privilege then
    if sqlerrm<>'Signed Platform Admin required' then raise; end if;
  end;
  begin
    perform public.admin_brain_onboarding_v1();
    raise exception 'Unsigned Onboarding caller unexpectedly passed';
  exception when insufficient_privilege then
    if sqlerrm<>'Signed Platform Admin required' then raise; end if;
  end;
  if has_function_privilege('anon','public.admin_brain_streams_v1()','EXECUTE')
    or not has_function_privilege('authenticated','public.admin_brain_streams_v1()','EXECUTE') then
    raise exception 'Streams uses the wrong public grant';
  end if;
end $test$;
do $readback$
declare
  provider uuid;
  own_course uuid;
  foreign_course uuid;
  run uuid;
  own_receipt bigint;
  foreign_receipt bigint;
  answer jsonb;
begin
  select c.provider_id,c.id into strict provider,own_course from catalogue.courses c
  join catalogue.providers p on p.id=c.provider_id
  join ref.countries k on k.id=p.country_id and k.iso_alpha2='AU'
  left join ref.provider_types t on t.id=p.provider_type_id
  where c.lifecycle_status='active' and coalesce(t.code,'') not in ('university','university_college')
  order by c.id limit 1;
  select c.id into strict foreign_course from catalogue.courses c
  where c.provider_id<>provider and c.lifecycle_status='active' order by c.id limit 1;
  insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id)
  values(provider,'scheduled','s1699 rolled-back Stream B fixture','provider.small',1,'source',provider)
  returning id into run;
  insert into pipeline.admin_control_events(area,action,target,detail)
  values('coverage','pilot_write_v1','catalogue.courses',jsonb_build_object('row_id',own_course))
  returning id into own_receipt;
  insert into pipeline.admin_control_events(area,action,target,detail)
  values('coverage','pilot_write_v1','catalogue.courses',jsonb_build_object('row_id',foreign_course))
  returning id into foreign_receipt;
  if security.brain_small_provider_readback_v1(run,array[own_receipt])#>>'{results,0,status}'
    is distinct from 'D57_VALIDATION_PENDING' then raise exception 'Receipt passed before the validator wrote an outcome'; end if;
  update pipeline.university_runs set stage_state=jsonb_build_object('d57_receipts',jsonb_build_array(own_receipt))
  where id=run;
  if security.brain_small_provider_validate_stage_v1(run,'small_provider_validate_receipts','{}')->>'status'
      is distinct from 'wait' then raise exception 'Configured Stream B stage failed to wait for proof'; end if;
  insert into pipeline.pilot_write_outcomes(receipt_event_id,state,reason,area,action,target_table,target_row,validator_version)
  values (own_receipt,'valid','matches','coverage','pilot_write_v1','catalogue.courses',own_course::text,'s1699 rollback fixture'),
         (foreign_receipt,'valid','matches','coverage','pilot_write_v1','catalogue.courses',foreign_course::text,'s1699 rollback fixture');
  if security.brain_small_provider_readback_v1(run,array[own_receipt])->'passed' is distinct from 'true'::jsonb then
    raise exception 'An in-scope validated D57 receipt failed read-back'; end if;
  if security.brain_small_provider_validate_stage_v1(run,'small_provider_validate_receipts','{}')->>'status'
      is distinct from 'done' then raise exception 'Configured Stream B stage failed to advance on a validated receipt'; end if;
  answer:=security.brain_small_provider_readback_v1(run,array[own_receipt,foreign_receipt]);
  if answer->'passed' is distinct from 'false'::jsonb or answer#>>'{results,1,status}' is distinct from 'D57_TARGET_OUT_OF_SCOPE'
    then raise exception 'A foreign provider receipt passed Stream B scope: %',answer; end if;
end $readback$;
-- COORD-285. Re-run the real failed Sydney English submission in rollback.
do $unbound_policy$
declare
  run constant uuid:='d98a3aa9-9e4e-4f02-ad69-31759613c404';
  ticket pipeline.workflow_requalifications;
  answer jsonb;
begin
  if not exists(select from pipeline.university_runs u where u.id=run and u.next_at is not null
    and u.report->'manifest_retry'->>'reason' like 'STAGE_ERROR: Qualification job lacks%') then
    raise exception 'The affected Sydney English run was not re-queued with its original hold evidence';
  end if;
  answer:=security.workflow_advance_v1(run);
  select * into strict ticket from pipeline.workflow_requalifications where run_id=run;
  if answer#>>'{answer,status}' is distinct from 'wait' or ticket.job_id is null
    or not exists (
      select from pipeline.reader_job_manifests m where m.job_id=ticket.job_id and m.route='page_text_v1'
        and m.items_count>0 and m.mappings @> jsonb_build_array(jsonb_build_object('provider_id',ticket.provider_id,
          'mapping_version',ticket.draft_version,'mapping_sha256',ticket.mapping_sha256))
    ) then raise exception 'The canonical first-party policy did not submit the exact pin: %',answer; end if;
end $unbound_policy$;
-- Charles Sturt already has a completed reader job. Resume qualification without another submission.
do $qualified_copy$
declare
  run constant uuid:='3e2f107e-425a-41b8-9a98-58fd90631bd7';
  prior_job uuid;
  ticket pipeline.workflow_requalifications;
  answer jsonb;
begin
  select job_id into strict prior_job from pipeline.workflow_requalifications where run_id=run;
  if prior_job is null or not exists(select from pipeline.university_runs u where u.id=run
    and u.next_at is not null and u.report->'qualification_retry'->>'reason'='STAGE_ERROR: column reference "reason" is ambiguous') then
    raise exception 'The Charles Sturt completed reader job was not preserved for retry';
  end if;
  answer:=security.workflow_advance_v1(run);
  select * into strict ticket from pipeline.workflow_requalifications where run_id=run;
  if ticket.job_id is distinct from prior_job or ticket.qualified_version is null
    or (answer#>>'{answer,status}' is distinct from 'done'
       and answer#>>'{answer,reason}' is distinct from 'D56_ACTIVATION_REFUSED') then
    raise exception 'Compared English qualification did not reach D56 on the original job: %',answer;
  end if;
end $qualified_copy$;
do $fresh_fields$
declare
  retry pipeline.workflow_requalifications;
  answer jsonb;
  current_job uuid;
begin
  select q.* into strict retry from pipeline.workflow_requalifications q
  where q.result ? 'fresh_read_retry' and q.module in ('fees','intakes') and q.job_id is null
  order by q.run_id limit 1;
  answer:=security.workflow_advance_v1(retry.run_id);
  select job_id into current_job from pipeline.workflow_requalifications where run_id=retry.run_id;
  if answer#>>'{answer,status}' is distinct from 'wait' or current_job is null
    or current_job::text=retry.result#>>'{fresh_read_retry,prior_job_id}'
    or not exists(select from pipeline.reader_job_manifests m where m.job_id=current_job and m.route='fields_v1'
      and m.reader_version='fields-v1-requal-'||retry.run_id
      and m.mappings @> jsonb_build_array(jsonb_build_object('provider_id',retry.provider_id,
        'mapping_version',retry.draft_version,'mapping_sha256',retry.mapping_sha256))) then
    raise exception 'A held fields job did not get one exact fresh retry: %',answer;
  end if;
end $fresh_fields$;
do $done$ begin raise exception 'CF-DBTEST-PASSED s1699 (AU scope, exact D57 read-back and three actual P0 replays)'; end $done$;
