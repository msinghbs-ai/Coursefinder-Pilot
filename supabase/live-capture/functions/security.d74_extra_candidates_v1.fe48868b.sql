CREATE OR REPLACE FUNCTION security.d74_extra_candidates_v1(p_year integer, p_limit integer)
 RETURNS TABLE(provider_id uuid, job_id uuid, field text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with eligible as (
    select distinct p.id provider_id, j.id job_id, f.field, coalesce(j.finished_at, j.created_at) finished_at
      from pipeline.reader_job_manifests m join pipeline.reader_jobs j on j.id = m.job_id
      cross join lateral jsonb_array_elements(m.mappings) map
      join catalogue.providers p on p.id = case when pg_input_is_valid(map->>'provider_id', 'uuid') then (map->>'provider_id')::uuid end
        and p.lifecycle_status = 'active'
      cross join (values ('deadline'), ('duration')) f(field)
     where j.state = 'done' and j.route = 'fields_v1' and m.fee_year = p_year
       and security.d74_job_mapping_qualified_v1(p.id, j.id)
       and coalesce(j.finished_at, j.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
       and case f.field
             when 'deadline' then exists (select from pipeline.reader_job_item_results r where r.job_id = j.id and r.status = 'ok'
                                            and jsonb_typeof(r.output->'closing_date') = 'object')
             else jsonb_typeof(security.reader_rule_v1(p.id, 'all', 'duration_patterns', null)) = 'array'
                  and jsonb_array_length(security.reader_rule_v1(p.id, 'all', 'duration_patterns', null)) > 0 end
       and not exists (select from pipeline.d74_extra_job_completion c where (c.provider_id, c.job_id, c.field, c.reporting_year) = (p.id, j.id, f.field, p_year))
       and security.d74_write_stop_v1(p.id, f.field, p_year) is null and security.engine_pick_ok_v1(p.id)  /* s1888 Engine control */  -- CF-247 PR N: a pending read-back gates nothing; only the stop rule
  ), next_per_field as (
    select distinct on (e.provider_id, e.field) e.* from eligible e
      left join lateral (select max(b.created_at) last_job_batch_at from pipeline.d74_field_batches b
                          where (b.reporting_year, b.field, b.provider_id, b.job_id) = (p_year, e.field, e.provider_id, e.job_id)) judged on true
     order by e.provider_id, e.field, judged.last_job_batch_at nulls first, e.finished_at desc, e.job_id
  )
  select e.provider_id, e.job_id, e.field from next_per_field e
    left join lateral (select max(b.created_at) last_batch_at from pipeline.d74_field_batches b
                        where (b.reporting_year, b.field, b.provider_id) = (p_year, e.field, e.provider_id)) activity on true
   order by activity.last_batch_at nulls first, e.finished_at desc, e.provider_id, e.field, e.job_id
   limit greatest(0, least(coalesce(p_limit, 0), security.pipeline_num_v1('d74.extra_jobs_per_tick', 2)::integer))
$function$
