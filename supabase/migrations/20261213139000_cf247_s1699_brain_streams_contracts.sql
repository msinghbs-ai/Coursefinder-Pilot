-- CF-247 s1699, COORD-283. Hourly AU field coverage and signed Admin reads for Streams and Onboarding.
-- Replaces: nothing.
-- Retires: nothing.

create table pipeline.brain_streams_hourly (
  hour timestamptz primary key,
  reporting_year integer not null check (reporting_year between 2000 and 2200),
  types jsonb not null check (jsonb_typeof(types)='array'),
  observed_at timestamptz not null
);
comment on table pipeline.brain_streams_hourly is 'Hourly AU course coverage grouped by registry provider type. Each denominator is the active course cohort for that provider type.';
alter table pipeline.brain_streams_hourly enable row level security;
revoke all on pipeline.brain_streams_hourly from public,anon,authenticated,service_role;

create function security.brain_streams_capture_v1(p_at timestamptz default now()) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  bucket timestamptz:=date_trunc('hour',p_at,'UTC');
  reporting_year integer:=extract(year from p_at at time zone 'Australia/Sydney')::int
     + security.pipeline_num_v1('gates.fee_year_ahead',1)::int;
  from_date date:=make_date(reporting_year,1,1);
  to_date date:=make_date(reporting_year+1,1,1);
  coverage jsonb;
begin
  if not pg_try_advisory_xact_lock(hashtext('brain-streams-hourly')) then return jsonb_build_object('busy',true); end if;
  with active_courses as materialized (
    select c.id,p.id as provider_id,coalesce(t.code,'unclassified') as provider_type
    from catalogue.courses c join catalogue.providers p on p.id=c.provider_id
    join ref.countries country on country.id=p.country_id and country.iso_alpha2='AU'
    left join ref.provider_types t on t.id=p.provider_type_id
    where c.lifecycle_status='active'
  ), fee_courses as (
    select distinct f.course_id from active_courses a join catalogue.course_fees f on f.course_id=a.id
    where f.status='active' and f.audience='international' and f.fee_year=reporting_year and f.amount is not null
  ), dated_courses as (
    select distinct i.course_id from active_courses a join catalogue.course_intakes i on i.course_id=a.id
    where i.status='active' and i.intake_year=reporting_year and i.start_date>=from_date and i.start_date<to_date
  ), admitted as (
    select g.course_id,
      bool_or(g.attribute='academic_entry') as entry,
      bool_or(g.attribute='official_url') as links,
      bool_or(g.attribute='english') as english,
      bool_or(g.attribute='description') as description
    from active_courses a join pipeline.course_attribute_coverage g on g.course_id=a.id and g.provider_id=a.provider_id
    where g.state='admitted' and g.attribute in ('academic_entry','official_url','english','description')
    group by g.course_id
  ), counts as (
    select a.provider_type,count(distinct a.provider_id) providers,count(*) courses,
      count(f.course_id) fees,count(i.course_id) intakes,count(*) filter(where c.entry) entry,
      count(*) filter(where c.links) links,count(*) filter(where c.english) english,
      count(*) filter(where c.description) description
    from active_courses a left join fee_courses f on f.course_id=a.id
    left join dated_courses i on i.course_id=a.id left join admitted c on c.course_id=a.id
    group by a.provider_type
  )
  select coalesce(jsonb_agg(jsonb_build_object('provider_type',r.provider_type,'providers',r.providers,'courses',r.courses,
    'fields',jsonb_build_object('fees',r.fees,'intakes',r.intakes,'entry',r.entry,'links',r.links,
      'english',r.english,'description',r.description)) order by r.provider_type),'[]') into coverage from counts r;

  insert into pipeline.brain_streams_hourly as dst(hour,reporting_year,types,observed_at)
  values(bucket,reporting_year,coverage,p_at)
  on conflict(hour) do update
  set reporting_year=excluded.reporting_year,types=excluded.types,observed_at=excluded.observed_at
  where dst.observed_at<=excluded.observed_at;
  return jsonb_build_object('hour',bucket,'provider_types',jsonb_array_length(coverage));
end $fn$;
revoke all on function security.brain_streams_capture_v1(timestamptz) from public,anon,authenticated,service_role;

create function public.admin_brain_streams_v1() returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare snapshot pipeline.brain_streams_hourly;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(),0)<6 then
    raise exception 'Signed Platform Admin required' using errcode='42501';
  end if;
  select * into snapshot from pipeline.brain_streams_hourly order by hour desc limit 1;
  return jsonb_build_object('country','AU','hour',snapshot.hour,'observed_at',snapshot.observed_at,
    'reporting_year',snapshot.reporting_year,'provider_types',coalesce(snapshot.types,'[]'));
end $fn$;
revoke all on function public.admin_brain_streams_v1() from public,anon,authenticated,service_role;
grant execute on function public.admin_brain_streams_v1() to authenticated;

create function public.admin_brain_onboarding_v1() returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare
  data jsonb;
  providers jsonb;
  inductions jsonb;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(),0)<6 then
    raise exception 'Signed Platform Admin required' using errcode='42501';
  end if;
  with latest as (
    select distinct on (template_key) template_key,version,label
    from pipeline.workflow_templates
    where state='active' and template_key in ('university.standard','university.requalify','provider.small')
    order by template_key,version desc
  ), rollup as (
    select t.template_key,t.version,t.label,count(r.id) filter(where r.state not in ('done','failed','refused') and r.next_at is not null) due,
      count(r.id) filter(where r.state not in ('done','failed','refused') and r.next_at is null and r.report ? 'held') held,
      count(r.id) filter(where r.state='done' and r.ended_at>=now()-interval '24 hours') done_24h
    from latest t left join pipeline.university_runs r on (r.template_key,r.template_version)=(t.template_key,t.version)
       and (r.ended_at is null or r.ended_at>=now()-interval '24 hours')
    group by t.template_key,t.version,t.label
  )
  select coalesce(jsonb_agg(to_jsonb(r) order by r.template_key),'[]') into data from rollup r;
  select coalesce(jsonb_agg(to_jsonb(p) order by p.country_code,p.status),'[]') into providers
  from (
    select c.iso_alpha2 as country_code,o.status,count(*) total
    from pipeline.provider_onboarding o join catalogue.providers p on p.id=o.provider_id
    join ref.countries c on c.id=p.country_id
    where o.finished_at is null or o.finished_at>=now()-interval '24 hours'
    group by c.iso_alpha2,o.status
  ) p;
  select coalesce(jsonb_agg(to_jsonb(i) order by i.country_code,i.status),'[]') into inductions
  from (
    select d.country_code,d.status,count(*) total from pipeline.layer1_source_inductions d
    where d.status in ('draft','dry_run','review') or d.updated_at>=now()-interval '24 hours'
    group by d.country_code,d.status
  ) i;
  return jsonb_build_object('workflows',data,'providers',providers,'source_inductions',inductions,'observed_at',now());
end $fn$;
revoke all on function public.admin_brain_onboarding_v1() from public,anon,authenticated,service_role;
grant execute on function public.admin_brain_onboarding_v1() to authenticated;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('brain-streams',null,'select security.brain_streams_capture_v1()',md5('select security.brain_streams_capture_v1()'),
  '43 * * * *','A',4,true,'live',10000,interval '3 hours','COORD-283 hourly AU coverage by provider type and field.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('brain-streams','Platform upkeep',27,'Record AU Streams coverage',
  'Captures hourly AU course field coverage and denominators for each registered provider type.',6,true,null);

insert into pipeline.release_records(release,migration_version,functions)
select 's1699','20261213139000',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure)))
from unnest(array['security.brain_streams_capture_v1(timestamptz)','public.admin_brain_streams_v1()','public.admin_brain_onboarding_v1()']) f;
