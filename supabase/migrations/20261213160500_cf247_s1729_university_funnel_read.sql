-- CF-247 s1729 (S2-Dev-B for S3-UI, 7 Dec 2026; gap closure plan v1.0 U-2, COORD-20261207-310): the signed per-university funnel read.
--   Autonomy › University funnel shows, for each university, pages stored, pages read, rows verified, admitted, held by reason and already
--   filled, by field, and its university runs refused by reason. It must match the database for the 19 priority universities and keep a
--   priority university with no results distinct from one with zero.
--   public.admin_university_funnel_v1() returns:
--   - reporting_year: the D74 intake reporting year, the same expression as admin_brain_overview_v1 (Melbourne year plus the setting
--     d74.intake_reporting_year_ahead);
--   - universities: every provider in pipeline.d74_intake_priority (the 19, with priority_rank), every provider with a D74 result for that
--     year, and every provider with a refused university run; none is cut by a limit (s930). Each carries in_cohort, priority_rank, fields
--     (its rows of security.d74_funnel_v1 for the year: pages_stored, pages_read, rows_ok, admitted, already_filled, d57_valid,
--     held_by_reason), has_results, runs_by_state over its live (non-sandbox) university runs, and refused: total, live and sandbox refused
--     runs and by_reason, the run template, whether it was a sandbox run, and the stage and reason recorded in report.held (or 'unrecorded'),
--     with runs and the last time. Sandbox runs are included because requalification (template university.requalify) runs as sandbox: its
--     refusals (MODULE_DID_NOT_QUALIFY, NO_COURSE_PAGE_PATTERN and others) are the admission gate's main blocker (gap plan G1).
--   Signed Platform Admin only (rank 6), the same check as the other Autonomy reads; executable by signed-in users, not by anon; read only.
-- Replaces: nothing (University funnel read admin_brain_overview_v1 › d74_funnel, which has no cohort or refusals; the overview is unchanged).
-- Retires: nothing.
-- One read function and its component register row. No table, job, setting or write. Nothing dropped or deleted. Consumer APIs untouched (G3).

create or replace function public.admin_university_funnel_v1()
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare
  v_year integer := extract(year from (now() at time zone 'Australia/Melbourne'))::integer
                    + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::integer;
  v_funnel jsonb;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then
    raise exception 'Signed Platform Admin required' using errcode = '42501';
  end if;
  v_funnel := security.d74_funnel_v1(v_year);
  return jsonb_build_object('reporting_year', v_year, 'universities', (
    with funnel as (
      select (f->>'provider_id')::uuid as provider_id, f - 'provider_id' - 'provider' as row
        from jsonb_array_elements(v_funnel) f
    ), refused as (
      select r.provider_id, r.template_key, r.sandbox, coalesce(r.report->'held'->>'stage', 'unrecorded') as stage,
             coalesce(r.report->'held'->>'reason', 'unrecorded') as reason, count(*) as runs, max(coalesce(r.ended_at, r.started_at)) as last_at
        from pipeline.university_runs r
       where r.state = 'refused' and r.provider_id is not null
       group by 1, 2, 3, 4, 5
    ), states as (
      select r.provider_id, jsonb_object_agg(r.state, r.n) as by_state
        from (select provider_id, state, count(*) as n from pipeline.university_runs
               where not sandbox and provider_id is not null group by 1, 2) r
       group by r.provider_id
    ), members as (
      select provider_id from pipeline.d74_intake_priority
      union select provider_id from funnel
      union select provider_id from refused
    )
    select coalesce(jsonb_agg(jsonb_build_object(
             'provider_id', m.provider_id, 'provider', p.display_name,
             'in_cohort', i.provider_id is not null, 'priority_rank', i.priority_rank,
             'has_results', exists (select 1 from funnel f where f.provider_id = m.provider_id),
             'fields', coalesce((select jsonb_agg(f.row order by f.row->>'field') from funnel f where f.provider_id = m.provider_id), '[]'::jsonb),
             'runs_by_state', coalesce(s.by_state, '{}'::jsonb),
             'refused', jsonb_build_object(
               'total', coalesce((select sum(x.runs) from refused x where x.provider_id = m.provider_id), 0),
               'live', coalesce((select sum(x.runs) from refused x where x.provider_id = m.provider_id and not x.sandbox), 0),
               'sandbox', coalesce((select sum(x.runs) from refused x where x.provider_id = m.provider_id and x.sandbox), 0),
               'by_reason', coalesce((select jsonb_agg(jsonb_build_object('template', x.template_key, 'sandbox', x.sandbox, 'stage', x.stage,
                                                                          'reason', x.reason, 'runs', x.runs, 'last_at', x.last_at)
                                              order by x.runs desc, x.sandbox, x.stage, x.reason)
                                        from refused x where x.provider_id = m.provider_id), '[]'::jsonb)))
           order by (i.provider_id is null), i.priority_rank, p.display_name, m.provider_id), '[]'::jsonb)
      from members m
      join catalogue.providers p on p.id = m.provider_id
      left join pipeline.d74_intake_priority i on i.provider_id = m.provider_id
      left join states s on s.provider_id = m.provider_id
  ));
end $function$;

comment on function public.admin_university_funnel_v1() is
  'CF-247 s1729 (U-2): per university, the D74 funnel by field for the reporting year, runs by state and refused runs by stage and reason; the 19 priority universities always listed. Signed Platform Admin only.';
revoke all on function public.admin_university_funnel_v1() from public, anon;
grant execute on function public.admin_university_funnel_v1() to authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'public.admin_university_funnel_v1', 'Operations', 'Autonomy', 'Signed per-university funnel: D74 results by field, runs by state, live and requalification refusals by reason, priority cohort (U-2)', 'active', 's1729', 'COORD-20261207-310')
on conflict do nothing;
