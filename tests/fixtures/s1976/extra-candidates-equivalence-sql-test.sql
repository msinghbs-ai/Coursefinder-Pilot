-- CF-247 s1976 ECB-1 (SS-Programme-Control #3340): the closing date and duration search gives the same answer as the live search it replaces, including
-- universities with duration patterns (positive duration eligibility) and a job already completed. The old search is the live body (md5
-- 8ef0335ea3f4103f2011793b2b67fa68) as a temporary function. Runs on a database with the live functions and s1976; rolled back.
begin;
set local session_replication_role = replica;
create temp table s1976_out(n int, label text, ok boolean, detail text) on commit drop;
create function pg_temp.s1976_old_candidates(p_year integer, p_limit integer)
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
$function$;
-- every eligible row, not the per-tick cap
update pipeline.platform_toolset_settings set value = to_jsonb(1000) where toolset_key = 'pipeline' and key = 'd74.extra_jobs_per_tick';
do $t$
declare y int := security.d74_reporting_year_v1(); a jsonb; b jsonb; n_dur int; p uuid; j uuid;
begin
  -- 1. as found
  select jsonb_agg(to_jsonb(x)) into a from pg_temp.s1976_old_candidates(y, 1000) x;
  select jsonb_agg(to_jsonb(x)) into b from security.d74_extra_candidates_v1(y, 1000) x;
  insert into s1976_out values (1, 'as found: the same rows in the same order', a is not distinct from b, coalesce(jsonb_array_length(b), 0)::text || ' rows');
  -- 2. duration patterns for every university with a done fields_v1 job in the look-back: duration becomes eligible
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason, created_by)
  select distinct 'provider', (map->>'provider_id')::uuid, 'all', 'duration_patterns', '["(\\d+) years?"]'::jsonb, 'active', 's1976 test', null::uuid
    from pipeline.reader_job_manifests m join pipeline.reader_jobs jb on jb.id = m.job_id cross join lateral jsonb_array_elements(m.mappings) map
   where jb.route = 'fields_v1' and jb.state = 'done' and m.fee_year = y and pg_input_is_valid(map->>'provider_id', 'uuid')
     and coalesce(jb.finished_at, jb.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer);
  select jsonb_agg(to_jsonb(x)) into a from pg_temp.s1976_old_candidates(y, 1000) x;
  select jsonb_agg(to_jsonb(x)) into b from security.d74_extra_candidates_v1(y, 1000) x;
  select count(*) into n_dur from jsonb_array_elements(coalesce(b, '[]')) e where e->>'field' = 'duration';
  insert into s1976_out values (2, 'with duration patterns: duration rows are eligible', n_dur > 0, n_dur::text || ' duration rows');
  insert into s1976_out values (3, 'with duration patterns: the same rows in the same order', a is not distinct from b, coalesce(jsonb_array_length(b), 0)::text || ' rows');
  -- 3. the first duration row's job is completed for duration: both searches move on alike
  select (e->>'provider_id')::uuid, (e->>'job_id')::uuid into p, j from jsonb_array_elements(b) e where e->>'field' = 'duration' limit 1;
  insert into pipeline.d74_extra_job_completion (provider_id, job_id, field, reporting_year) values (p, j, 'duration', y);
  select jsonb_agg(to_jsonb(x)) into a from pg_temp.s1976_old_candidates(y, 1000) x;
  select jsonb_agg(to_jsonb(x)) into b from security.d74_extra_candidates_v1(y, 1000) x;
  insert into s1976_out values (4, 'a completed job is no longer offered, alike', a is not distinct from b
    and not exists (select 1 from jsonb_array_elements(b) e where e->>'job_id' = j::text and e->>'field' = 'duration'), coalesce(jsonb_array_length(b), 0)::text || ' rows');
  -- 4. a university with no rules row for duration loses its duration rows, alike
  delete from pipeline.reader_rules where provider_id = p and rule_key = 'duration_patterns' and reason = 's1976 test';
  select jsonb_agg(to_jsonb(x)) into a from pg_temp.s1976_old_candidates(y, 1000) x;
  select jsonb_agg(to_jsonb(x)) into b from security.d74_extra_candidates_v1(y, 1000) x;
  insert into s1976_out values (5, 'without its duration patterns a university has no duration row, alike', a is not distinct from b
    and not exists (select 1 from jsonb_array_elements(b) e where e->>'provider_id' = p::text and e->>'field' = 'duration'), coalesce(jsonb_array_length(b), 0)::text || ' rows');
end $t$;
select n, label, ok, detail from s1976_out order by n;
select count(*) filter (where ok) passed, count(*) total from s1976_out;
rollback;
