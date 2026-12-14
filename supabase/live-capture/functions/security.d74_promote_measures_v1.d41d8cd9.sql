CREATE OR REPLACE FUNCTION security.d74_promote_measures_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with y as (select extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int y),
  backlog as (
    select count(*) n from (
      select distinct (m->>'provider_id')::uuid pid, j.id jid, f.fld
        from pipeline.reader_jobs j join pipeline.reader_job_manifests mf on mf.job_id = j.id and mf.fee_year = (select y from y)
        cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) m
        cross join (values ('fees'), ('english')) f(fld)
       where j.route = 'fields_v1' and j.state = 'done' and pg_input_is_valid(m->>'provider_id', 'uuid')
         and coalesce(j.finished_at, j.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::int)) x
     where not exists (select from pipeline.d74_job_judgements g where (g.provider_id, g.job_id, g.field, g.reporting_year) = (x.pid, x.jid, x.fld, (select y from y))))
  select jsonb_build_object(
    'candidates_last_hour', (select count(*) from pipeline.d74_proved_candidates c where c.created_at >= now() - interval '1 hour'),  -- fixed: the measure's own window
    'promoter_last_hour', (select jsonb_build_object('runs', count(*), 'jobs', coalesce(sum(r.jobs), 0), 'rows', coalesce(sum(r.rows_judged), 0), 'admitted', coalesce(sum(r.rows_admitted), 0),
                            'ms_per_1000_rows', case when sum(r.rows_judged) > 0 then round(1000.0 * sum(r.ms) / sum(r.rows_judged)) end)
                             from pipeline.d74_promote_runs r where r.started_at >= now() - interval '1 hour'),  -- fixed: the measure's own window
    'judged_last_hour', (select coalesce(jsonb_object_agg(z.field, z.n), '{}'::jsonb) from (select g.field, count(*) n from pipeline.d74_job_judgements g
                           where g.field in ('fees', 'english') and g.last_judged_at >= now() - interval '1 hour' group by 1) z),  -- fixed: the measure's own window
    'backlog_unjudged', (select n from backlog),
    'drain_hours', (select case when count(*) > 0 then round((select n from backlog)::numeric / count(*), 1) end from pipeline.d74_job_judgements g
                     where g.field in ('fees', 'english') and g.last_judged_at >= now() - interval '1 hour'))  -- fixed: the measure's own window
$function$
