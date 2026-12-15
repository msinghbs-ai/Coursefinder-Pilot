-- PROBE BRANCH ONLY (never merged): step timings of the remaining security.layer1_plan_finish_v1 steps for run 93dd62bd, rolled back.
-- Replaces: nothing
-- Retires: nothing
set local statement_timeout = '900s';  -- fixed: rehearsal transaction only
set local lock_timeout = '30s';  -- fixed: rehearsal transaction only
do $prof$
declare p pipeline.layer1_run_plans; v_country uuid; v_ids uuid[]; v_n int; t timestamptz; o jsonb := '{}';
begin
  select * into p from pipeline.layer1_run_plans where run_id = '93dd62bd-90b2-4cfe-a41c-4ea64d05aa5a';
  select s.country_id into v_country from pipeline.sources s where s.id = p.source_id;
  select array_agg(distinct c.id) into v_ids from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
    join catalogue.providers pv on pv.id = c.provider_id and pv.country_id = v_country
   where lower(cr.scheme) = 'cricos' and upper(cr.registration_code) = any(select upper(k) from unnest(p.departed_keys) k) and c.lifecycle_status = 'active';
  update catalogue.courses set lifecycle_status = 'inactive', updated_at = now() where id = any(v_ids) and lifecycle_status = 'active';
  t := clock_timestamp();
  update pipeline.layer1_course_retirements r set reactivated_at = now()
   where r.reactivated_at is null and exists (select 1 from catalogue.courses c where c.id = r.course_id and c.lifecycle_status = 'active');
  get diagnostics v_n = row_count;
  o := o || jsonb_build_object('0_reactivated_mark_ms', (extract(epoch from clock_timestamp() - t) * 1000)::int, '0_n', v_n); t := clock_timestamp();
  with gone as (select distinct c.provider_id from catalogue.courses c where c.id = any(v_ids)),
  empty as (select g.provider_id from gone g where not exists (select 1 from catalogue.courses c2 where c2.provider_id = g.provider_id and c2.lifecycle_status = 'active')),
  ins as (insert into pipeline.layer1_provider_departures(provider_id, run_id, courses_retired, note)
          select e.provider_id, p.run_id, 1, 'profile (rolled back)' from empty e returning 1)
  select count(*) into v_n from ins;
  o := o || jsonb_build_object('7_provider_departures_with_archive_ms', (extract(epoch from clock_timestamp() - t) * 1000)::int, '7_n', v_n); t := clock_timestamp();
  update catalogue.providers pv set last_verified_at = now()
   where pv.country_id = v_country and pv.lifecycle_status = 'active' and (pv.last_verified_at is null or pv.last_verified_at < now() - make_interval(days => security.pipeline_num_v1('layer1.reverify_after_days', 30)::int))
     and exists (select 1 from catalogue.courses c where c.provider_id = pv.id and c.lifecycle_status = 'active' and c.last_verified_at >= now() - interval '1 hour');
  get diagnostics v_n = row_count;
  o := o || jsonb_build_object('12_provider_verify_ms', (extract(epoch from clock_timestamp() - t) * 1000)::int, '12_n', v_n); t := clock_timestamp();
  insert into search.refresh_requests(requested_by) values ('profile (rolled back)');
  o := o || jsonb_build_object('13_refresh_insert_ms', (extract(epoch from clock_timestamp() - t) * 1000)::int);
  raise exception 'CF-S1960-PROFILE2-ROLLED-BACK %', o;
end $prof$;
