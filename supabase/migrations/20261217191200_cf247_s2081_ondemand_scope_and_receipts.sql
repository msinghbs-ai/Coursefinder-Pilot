-- CF-247 s2081 UI-OnDemandRunNow corrections, inside the approved items (UI-OnDemandRunNow, Platform Admin 20 Dec 2026 about 11:20 AEDT;
-- Engine-RunFailsOnAllMissingReceipts, about 12:25; COORD-S1 release 64 §2: fixes inside an approved item are covered). Raised by SS-Programme-Control
-- 20 Dec 2026 12:16 (P0 join scope) and 13:16 (#3986 per-field receipt integrity).
--   * public.admin_ondemand_run_v1 (guarded edit), join: an open run is joined only when it is an on-demand run whose own steps are exactly the
--     request's steps (the same set, or both the whole workflow). Its steps, owner request and override are kept; the request is added to its joined
--     list. Any other open run (a scheduled run, a broader or narrower step set, an unattached run) is refused for that university with
--     INCOMPATIBLE_OPEN_RUN and nothing about it changes. Before, a join replaced the run's on-demand object and dropped its steps, so every stage ran.
--   * security.ondemand_run_fields_v1 (replaced): per field, only what is bound to this run's own controller cycle:
--       - receipts are the written rows themselves (catalogue course_fees or course_intakes row ids, from pipeline.mdg_cycle_admitted_rows_v1) for
--         courses whose refresh revision for that field was requested in this cycle; admitted is the number of those distinct courses, split into
--         first_fill (no earlier revision for that course and field) and refreshed. Writer counts never make a course admitted;
--       - jobs (job id and its item counts) are listed apart from receipts; failed counts the missing, failed and refused items of jobs started for
--         that field only; a job started for both fields is reported once, under the run's shared_read, never in both fields;
--       - unchanged and writer reasons count only when that field's jobs returned at least one ok result;
--       - a hold whose courses are not counted (a skipped module, a field not on the container route, a run that never read) is reported with an
--         unknown count (null), never as every active course; the cycle's stop is counted on that field's cohort keys.
--   * security.ondemand_settle_v1 (guarded edit): the D74 rows in a settled result are those of the request's own runs' cycle jobs, not every batch of
--     the same university since the request was accepted.
-- Generic: no catalogue value. G3 untouched. No setting changed. Nothing dropped or deleted. Spend: none.
-- Replaces: the join that dropped an open run's steps; per-field counts taken from report counts and job ids shown as receipts; settle's D74
--   counts by university and time
-- Retires: nothing
-- Guards: md5 pre-checks; each edit point found the expected number of times. Spec: tests/uat/cf-247-s2081-ondemand-scope-and-receipts-contract.spec.mjs.
-- Rolled-back proof: supabase/tests/s2081_ondemand_scope_and_receipts.sql.

set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[], p_times int[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2081 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> p_times[i] then raise exception 's2081 pre-check: %: fragment % must occur % time(s) (found %)', p_sig, i, p_times[i], v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('public.admin_ondemand_run_v1(jsonb,text[],text)'::regprocedure, 'efd5295bdb076f96b4c0db7cde4c4eb5',
  array[
$o1$  v_stored boolean; v_route jsonb;  -- CF-247 s2076 UI-OnDemandRunNow$o1$,
$o2$          -- join the open run: it keeps its own steps, and is advanced first with the override flag
          if v_open.template_key is null then perform security.workflow_attach_v1(v_open.id, v_tpl, v_reason); end if;
          update pipeline.university_runs u
             set stage_state = coalesce(u.stage_state, '{}'::jsonb) || jsonb_build_object('ondemand', jsonb_build_object('request', v_req, 'override', true, 'joined', true)),
                 next_at = case when u.next_at is null and u.template_key is not null and v_open.template_key is not null then null else now() end
           where u.id = v_open.id;$o2$
  ],
  array[
$n1$  v_stored boolean; v_route jsonb;  -- CF-247 s2076 UI-OnDemandRunNow
  v_open_steps text[];  -- CF-247 s2081: the open run's own on-demand steps$n1$,
$n2$          -- CF-247 s2081 (SS-Programme-Control 12:16 P0): join only an on-demand run whose own steps are exactly these steps (the same set, or both
          -- the whole workflow); keep its steps, owner request and override, and add this request to its joined list. Anything else is refused for
          -- this university and the open run is not changed.
          if v_open.template_key is null or jsonb_typeof(v_open.stage_state->'ondemand') is distinct from 'object' then
            raise exception 'INCOMPATIBLE_OPEN_RUN: the open run of this university is not an on-demand run (run %)', v_open.id;
          end if;
          v_open_steps := case when jsonb_typeof(v_open.stage_state->'ondemand'->'steps') = 'array'
                               then array(select jsonb_array_elements_text(v_open.stage_state->'ondemand'->'steps')) end;
          if not ((v_open_steps is null and v_all) or (v_open_steps is not null and not v_all and v_open_steps @> v_stage_steps and v_open_steps <@ v_stage_steps)) then
            raise exception 'INCOMPATIBLE_OPEN_RUN: the open run of this university runs other steps (run %, steps %)', v_open.id,
              coalesce(array_to_string(v_open_steps, ', '), 'whole workflow');
          end if;
          update pipeline.university_runs u
             set stage_state = jsonb_set(u.stage_state, '{ondemand,joined_requests}',
                                         coalesce(u.stage_state->'ondemand'->'joined_requests', '[]'::jsonb) || jsonb_build_array(v_req)),
                 next_at = case when u.next_at is null then null else least(u.next_at, now()) end
           where u.id = v_open.id;$n2$
  ],
  array[1, 1]);

select pg_temp.cf_edit_def('security.ondemand_settle_v1(uuid)'::regprocedure, 'e865d659dc2c1a61ad4f19da681c8434',
  array[
$o1$where b.provider_id = any(q.provider_ids) and b.created_at >= q.accepted_at$o1$,
$o2$                                                                    'fields', security.ondemand_run_fields_v1(u.id, q.preview->'route')) order by p.display_name), '[]'::jsonb)$o2$
  ],
  array[
$n1$where b.job_id::text in (select jsonb_array_elements_text(cy.jobs) from pipeline.university_runs ru join pipeline.mdg_cycles cy  -- CF-247 s2081: this request's own runs
                                                 on cy.id = case when pg_input_is_valid(ru.stage_state->>'cycle', 'uuid') then (ru.stage_state->>'cycle')::uuid end
                                                where ru.id = any(q.run_ids || q.joined_run_ids))$n1$,
$n2$                                                                    'fields', security.ondemand_run_fields_v1(u.id, q.preview->'route'),
                                                                    'shared_read', security.ondemand_run_shared_read_v1(u.id)) order by p.display_name), '[]'::jsonb)  -- CF-247 s2081$n2$
  ],
  array[2, 1]);

create or replace function security.ondemand_run_fields_v1(p_run uuid, p_route jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
-- CF-247 s2078, s2081: per-field result of one university run, bound to that run's own controller cycle (read-only). See the migration header.
declare u pipeline.university_runs; y pipeline.mdg_cycles; v jsonb := '{}'::jsonb; f text; h jsonb; o jsonb; e jsonb; k text; n numeric;
        v_jobs text[]; v_rc record; v_stop text; v_settled boolean; v_ok bigint; v_skip text;
begin
  select * into u from pipeline.university_runs r where r.id = p_run;
  if u.id is null then return null; end if;
  v_settled := u.state in ('done', 'failed', 'refused');
  if pg_input_is_valid(u.stage_state->>'cycle', 'uuid') then
    select * into y from pipeline.mdg_cycles c where c.id = (u.stage_state->>'cycle')::uuid;
  end if;
  v_stop := nullif(split_part(coalesce(y.report->>'stop', ''), ' (', 1), '');
  for f in select x->>'field' from jsonb_array_elements(case when jsonb_typeof(p_route->'container') = 'array' then p_route->'container' else '[]'::jsonb end) x loop
    o := jsonb_build_object('admitted', 0, 'first_fill', 0, 'refreshed', 0, 'unchanged', 0, 'failed', 0, 'held_by_reason', '{}'::jsonb,
                            'receipts', '[]'::jsonb, 'jobs', '[]'::jsonb, 'state', case when v_settled then 'settled' else 'running' end);
    v_skip := y.report->'modules'->(u.provider_id::text)->'skipped'->>f;
    if y.id is null then
      if v_settled then o := jsonb_set(o, '{held_by_reason}', jsonb_build_object(coalesce(u.report->'closed_held'->>'reason', 'NOT_READ'), null)); end if;
    elsif v_skip is not null then
      o := jsonb_set(o, '{held_by_reason}', jsonb_build_object(v_skip, null));
    else
      -- the jobs started for this field only; a job for both fields is reported once, under shared_read
      v_jobs := array(select x #>> '{}' from jsonb_array_elements(coalesce(y.jobs, '[]'::jsonb)) x where y.job_domains->>(x #>> '{}') = f);
      o := jsonb_set(o, '{jobs}', coalesce((select jsonb_agg(jsonb_build_object('job_id', r.job_id, 'items', r.items_total, 'ok', r.results_ok,
                                    'failed', r.results_failed, 'missing', r.recorded_missing, 'refused', r.recorded_refused))
                                    from pipeline.reader_job_receipts_v1 r where r.job_id::text = any (v_jobs)), '[]'::jsonb));
      select coalesce(sum(r.results_failed + r.recorded_missing + r.recorded_refused), 0) failed, coalesce(sum(r.results_ok), 0) ok into v_rc
        from pipeline.reader_job_receipts_v1 r where r.job_id::text = any (v_jobs);
      v_ok := v_rc.ok;
      o := jsonb_set(o, '{failed}', to_jsonb(v_rc.failed));
      -- receipts: the rows this cycle wrote, for courses whose refresh revision for this field was requested in this cycle
      o := jsonb_set(o, '{receipts}', coalesce((
             select jsonb_agg(jsonb_build_object('receipt_id', f || ':' || a.row_id, 'course_id', a.course_id) order by a.course_id, a.row_id)
               from pipeline.mdg_cycle_admitted_rows_v1 a
              where a.cycle_id = y.id and a.domain = f
                and exists (select 1 from pipeline.refresh_revisions rr where rr.course_id = a.course_id and rr.projection_contract = 'courses'
                              and rr.scope_key = f and rr.requested_at >= y.started_at)), '[]'::jsonb));
      select count(distinct a.course_id) n_all,
             count(distinct a.course_id) filter (where not exists (select 1 from pipeline.refresh_revisions rp where rp.course_id = a.course_id
                                                       and rp.projection_contract = 'courses' and rp.scope_key = f and rp.requested_at < y.started_at)) n_first
        into v_rc
        from pipeline.mdg_cycle_admitted_rows_v1 a
       where a.cycle_id = y.id and a.domain = f
         and exists (select 1 from pipeline.refresh_revisions rr where rr.course_id = a.course_id and rr.projection_contract = 'courses'
                       and rr.scope_key = f and rr.requested_at >= y.started_at);
      o := o || jsonb_build_object('admitted', v_rc.n_all, 'first_fill', v_rc.n_first, 'refreshed', v_rc.n_all - v_rc.n_first);
      -- writer outcomes count only when this field's jobs returned results
      if v_ok > 0 then
        for e in select x from jsonb_array_elements(case when jsonb_typeof(y.report->f) = 'array' then y.report->f else '[]'::jsonb end) x
                  where (x->>'job') = any (v_jobs) loop
          for k, n in select c.key, c.value::numeric from jsonb_each_text(case when jsonb_typeof(e->'counts') = 'object' then e->'counts' else '{}'::jsonb end) c
                       where c.value ~ '^[0-9]+$' and c.key <> 'admitted' loop
            if k = 'unchanged' then o := jsonb_set(o, '{unchanged}', to_jsonb((o->>'unchanged')::numeric + n));
            else o := jsonb_set(o, array['held_by_reason', k], to_jsonb(coalesce((o->'held_by_reason'->>k)::numeric, 0) + n)); end if;
          end loop;
          if e->>'held' ~ '^[0-9]+$' and (e->>'held')::numeric > 0 then
            o := jsonb_set(o, '{held_by_reason,HELD:FENCED}', to_jsonb(coalesce((o->'held_by_reason'->>'HELD:FENCED')::numeric, 0) + (e->>'held')::numeric));
          end if;
        end loop;
      end if;
      if v_stop is not null and (o->>'admitted')::numeric = 0 then
        o := jsonb_set(o, array['held_by_reason', v_stop],
               to_jsonb((select count(*) from pipeline.mdg_burst_cohort c where c.burst_id = case when pg_input_is_valid(y.bursts->f->>'burst_id', 'uuid') then (y.bursts->f->>'burst_id')::uuid end)));
        o := o || jsonb_build_object('stop', y.report->>'stop');
      end if;
    end if;
    v := v || jsonb_build_object(f, o);
  end loop;
  for h in select x from jsonb_array_elements(case when jsonb_typeof(p_route->'held') = 'array' then p_route->'held' else '[]'::jsonb end) x loop
    v := v || jsonb_build_object(h->>'field', jsonb_build_object('admitted', 0, 'first_fill', 0, 'refreshed', 0, 'unchanged', 0, 'failed', 0,
                                   'held_by_reason', jsonb_build_object(h->>'hold', null), 'receipts', '[]'::jsonb, 'jobs', '[]'::jsonb,
                                   'state', case when v_settled then 'settled' else 'running' end));
  end loop;
  return v;
end $function$;
comment on function security.ondemand_run_fields_v1(uuid, jsonb) is
  'CF-247 s2078, s2081: per-field result of one on-demand university run, bound to its own controller cycle: written rows as receipts, admitted courses (first fill or refreshed), field jobs apart, failed items of that field''s jobs, unknown counts as null; read-only.';
revoke all on function security.ondemand_run_fields_v1(uuid, jsonb) from public, anon, authenticated;

create or replace function security.ondemand_run_shared_read_v1(p_run uuid)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
-- CF-247 s2081: the reader jobs of a run's cycle started for both fields, reported once for the run (never counted inside a field)
select coalesce(jsonb_agg(jsonb_build_object('job_id', r.job_id, 'items', r.items_total, 'ok', r.results_ok, 'failed', r.results_failed,
                                             'missing', r.recorded_missing, 'refused', r.recorded_refused)), '[]'::jsonb)
  from pipeline.university_runs u
  join pipeline.mdg_cycles y on y.id = case when pg_input_is_valid(u.stage_state->>'cycle', 'uuid') then (u.stage_state->>'cycle')::uuid end
  cross join lateral jsonb_array_elements_text(coalesce(y.jobs, '[]'::jsonb)) j(job)
  join pipeline.reader_job_receipts_v1 r on r.job_id::text = j.job
 where u.id = p_run and coalesce(y.job_domains->>j.job, 'both') not in ('fees', 'intakes')
$function$;
comment on function security.ondemand_run_shared_read_v1(uuid) is
  'CF-247 s2081: the reader jobs of an on-demand run''s cycle started for both fields, with their item counts, reported once for the run; read-only.';
revoke all on function security.ondemand_run_shared_read_v1(uuid) from public, anon, authenticated;

select pg_temp.cf_edit_def('public.admin_ondemand_requests_v1(uuid)'::regprocedure, '2095948de5c934366fc7aace30a03abc',
  array[
$o1$                                                                            'fields', security.ondemand_run_fields_v1(u.id, r.preview->'route')) order by p.display_name), '[]'::jsonb)$o1$
  ],
  array[
$n1$                                                                            'fields', security.ondemand_run_fields_v1(u.id, r.preview->'route'),
                                                                            'shared_read', security.ondemand_run_shared_read_v1(u.id)) order by p.display_name), '[]'::jsonb)  -- CF-247 s2081$n1$
  ],
  array[1]);
