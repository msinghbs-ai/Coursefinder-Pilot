do $test$
declare
  reporting_year integer:=extract(year from (now() at time zone 'Australia/Melbourne'))::integer
    +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer;
  current_intake record;
  current_field record;
  next_intake uuid;
  next_field record;
begin
  if (select count(*) from security.d74_intake_candidates_v1(reporting_year,2))<>2
    or (select count(*) from security.d74_field_candidates_v1(reporting_year,2))<>2 then
    raise exception 'D-5: two real eligible scopes per queue are required for the rotation rehearsal';
  end if;
  select * into strict current_intake from security.d74_intake_candidates_v1(reporting_year,1);
  select * into strict current_field from security.d74_field_candidates_v1(reporting_year,1);

  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state,created_at)
  values(current_intake.provider_id,current_intake.job_id,'intakes',reporting_year,'done',clock_timestamp()),
    (current_field.provider_id,current_field.job_id,current_field.field,reporting_year,'done',clock_timestamp());
  select p.provider_id into strict next_intake from security.d74_intake_candidates_v1(reporting_year,1) p;
  select * into strict next_field from security.d74_field_candidates_v1(reporting_year,1);
  if next_intake=current_intake.provider_id
    or (next_field.provider_id,next_field.field)=(current_field.provider_id,current_field.field) then
    raise exception 'D-5: a just-served provider or field blocked the next eligible scope';
  end if;

  if not exists(select from pipeline.d74_intake_priority where priority_rank=1
      and provider_id='de6d32b0-f91b-4dd0-a3da-a542f1aba5f2')
    or not exists(select from pipeline.d74_intake_priority where priority_rank=2
      and provider_id='1719c3ba-1ddf-483e-935e-c750124ba99c')
    or not exists(select from pipeline.d74_intake_priority where priority_rank=3
      and provider_id='4f86e09a-557c-4544-a0a3-3eb5dc8468a9') then
    raise exception 'D-5: provider rotation disturbed the first pass priority';
  end if;
  raise exception 'CF-DBTEST-PASSED s1734 real intake and fee/IELTS queues rotated immediately after serving a scope: intake % -> %, field % -> %',
    current_intake.provider_id,next_intake,current_field.provider_id,next_field.provider_id;
end $test$;
