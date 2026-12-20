-- CF-247 s2078 UI-OnDemandRunNow per-field result (inside the Platform Admin's approval by name of UI-OnDemandRunNow, 20 Dec 2026 about 11:20 AEDT;
-- COORD-S1 release 63 §2 item 3 and release 66 item 3; shape: S2-Build #3972 for Pilot #2396).
--   * security.ondemand_run_fields_v1(run, route) (new, read-only): per field of one university run, the counts the screen and the API read:
--       { <field>: { admitted, unchanged, failed, held_by_reason: { <REASON>: n }, receipts: [ { receipt_id } ], stop?, state } }
--     - container fields (the route's container list): from the run's controller cycle: admitted and unchanged from each admitting job's counts, other
--       count keys and the fence's held items as reasons, failed from the job receipts (failed, missing and refused items), the cycle's stop as a reason
--       when nothing was admitted, a module the cycle skipped as its reason; receipts are the reader jobs of that field;
--     - held fields (the route's held list): their typed hold as the reason, counted in the university's active courses; no receipt.
--   * security.ondemand_settle_v1 (guarded edit): the settled result carries universities: [{ provider_id, name, run_id, fields }].
--   * public.admin_ondemand_requests_v1 (guarded edit): each request carries by_university with the same fields, live while it runs.
-- Generic: no catalogue value. G3 untouched. No setting changed. Nothing dropped or deleted. Spend: none.
-- Replaces: the request result with run totals only (no per-field figures)
-- Retires: nothing
-- Guards: md5 pre-checks; each edit point found exactly once. Spec: tests/uat/cf-247-s2078-ondemand-per-field-result-contract.spec.mjs.
-- Rolled-back proof: supabase/tests/s2078_ondemand_per_field_result.sql.

set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

create or replace function security.ondemand_run_fields_v1(p_run uuid, p_route jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
-- CF-247 s2078: per-field result of one university run (read-only); see the migration header for the shape
declare u pipeline.university_runs; y pipeline.mdg_cycles; v jsonb := '{}'::jsonb; f text; h jsonb; o jsonb; e jsonb; k text; n numeric;
        v_courses int; v_jobs text[]; v_rc record; v_stop text; v_settled boolean;
begin
  select * into u from pipeline.university_runs r where r.id = p_run;
  if u.id is null then return null; end if;
  v_settled := u.state in ('done', 'failed', 'refused');
  if pg_input_is_valid(u.stage_state->>'cycle', 'uuid') then
    select * into y from pipeline.mdg_cycles c where c.id = (u.stage_state->>'cycle')::uuid;
  end if;
  select count(*) into v_courses from catalogue.courses c where c.provider_id = u.provider_id and c.lifecycle_status = 'active';
  v_stop := nullif(split_part(coalesce(y.report->>'stop', ''), ' (', 1), '');
  for f in select x->>'field' from jsonb_array_elements(case when jsonb_typeof(p_route->'container') = 'array' then p_route->'container' else '[]'::jsonb end) x loop
    o := jsonb_build_object('admitted', 0, 'unchanged', 0, 'failed', 0, 'held_by_reason', '{}'::jsonb, 'receipts', '[]'::jsonb,
                            'state', case when v_settled then 'settled' else 'running' end);
    if y.id is null then
      if v_settled then
        o := jsonb_set(o, '{held_by_reason}', jsonb_build_object(coalesce(u.report->'closed_held'->>'reason', 'NOT_READ'), v_courses));
      end if;
    elsif coalesce(y.report->'modules'->(u.provider_id::text)->'skipped', '{}'::jsonb) ? f then
      o := jsonb_set(o, '{held_by_reason}', jsonb_build_object(y.report->'modules'->(u.provider_id::text)->'skipped'->>f, v_courses));
    else
      -- the field's jobs: named for it, or named for both (a job not named reads both)
      v_jobs := array(select x #>> '{}' from jsonb_array_elements(coalesce(y.jobs, '[]'::jsonb)) x
                       where coalesce(y.job_domains->>(x #>> '{}'), 'both') in (f, 'both'));
      o := jsonb_set(o, '{receipts}', coalesce((select jsonb_agg(jsonb_build_object('receipt_id', j)) from unnest(v_jobs) j), '[]'::jsonb));
      select coalesce(sum(r.results_failed), 0) + coalesce(sum(r.recorded_missing), 0) + coalesce(sum(r.recorded_refused), 0) failed into v_rc
        from pipeline.reader_job_receipts_v1 r where r.job_id::text = any (v_jobs);
      o := jsonb_set(o, '{failed}', to_jsonb(v_rc.failed));
      for e in select x from jsonb_array_elements(case when jsonb_typeof(y.report->f) = 'array' then y.report->f else '[]'::jsonb end) x loop
        for k, n in select c.key, c.value::numeric from jsonb_each_text(case when jsonb_typeof(e->'counts') = 'object' then e->'counts' else '{}'::jsonb end) c
                     where c.value ~ '^[0-9]+$' loop
          if k in ('admitted', 'unchanged') then o := jsonb_set(o, array[k], to_jsonb((o->>k)::numeric + n));
          else o := jsonb_set(o, array['held_by_reason', k], to_jsonb(coalesce((o->'held_by_reason'->>k)::numeric, 0) + n)); end if;
        end loop;
        if e->>'held' ~ '^[0-9]+$' and (e->>'held')::numeric > 0 then
          o := jsonb_set(o, '{held_by_reason,HELD:FENCED}', to_jsonb(coalesce((o->'held_by_reason'->>'HELD:FENCED')::numeric, 0) + (e->>'held')::numeric));
        end if;
      end loop;
      if v_stop is not null and (o->>'admitted')::numeric = 0 then
        o := jsonb_set(o, array['held_by_reason', v_stop],
               to_jsonb((select count(*) from pipeline.mdg_burst_cohort c where c.burst_id = case when pg_input_is_valid(y.bursts->f->>'burst_id', 'uuid') then (y.bursts->f->>'burst_id')::uuid end)));
        o := o || jsonb_build_object('stop', y.report->>'stop');
      end if;
    end if;
    v := v || jsonb_build_object(f, o);
  end loop;
  for h in select x from jsonb_array_elements(case when jsonb_typeof(p_route->'held') = 'array' then p_route->'held' else '[]'::jsonb end) x loop
    v := v || jsonb_build_object(h->>'field', jsonb_build_object('admitted', 0, 'unchanged', 0, 'failed', 0,
                                   'held_by_reason', jsonb_build_object(h->>'hold', v_courses), 'receipts', '[]'::jsonb,
                                   'state', case when v_settled then 'settled' else 'running' end));
  end loop;
  return v;
end $function$;
comment on function security.ondemand_run_fields_v1(uuid, jsonb) is
  'CF-247 s2078: per-field result of one on-demand university run (admitted, unchanged, failed, held_by_reason, receipts), from its controller cycle and the request route; read-only.';
revoke all on function security.ondemand_run_fields_v1(uuid, jsonb) from public, anon, authenticated;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2078 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2078 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.ondemand_settle_v1(uuid)'::regprocedure, '4666e59c7356fc1bbb39fd8952e86bc3',
  array[
$o1$      'settled_at', now(), 'runs', v_runs,$o1$
  ],
  array[
$n1$      'settled_at', now(), 'runs', v_runs,
      -- CF-247 s2078: per university and field (S2-Build #3972 shape)
      'universities', (select coalesce(jsonb_agg(jsonb_build_object('provider_id', u.provider_id, 'name', p.display_name, 'run_id', u.id,
                                                                    'fields', security.ondemand_run_fields_v1(u.id, q.preview->'route')) order by p.display_name), '[]'::jsonb)
                         from pipeline.university_runs u join catalogue.providers p on p.id = u.provider_id
                        where u.id = any(q.run_ids || q.joined_run_ids)),$n1$
  ]);

select pg_temp.cf_edit_def('public.admin_ondemand_requests_v1(uuid)'::regprocedure, '70452c006ed529d914ca0d4f264573a9',
  array[
$o1$             'result', r.result, 'closed_at', r.closed_at) j$o1$
  ],
  array[
$n1$             'result', r.result, 'closed_at', r.closed_at,
             -- CF-247 s2078: per university and field, live while the request runs (S2-Build #3972 shape)
             'by_university', (select coalesce(jsonb_agg(jsonb_build_object('provider_id', u.provider_id, 'name', p.display_name, 'run_id', u.id,
                                                                            'fields', security.ondemand_run_fields_v1(u.id, r.preview->'route')) order by p.display_name), '[]'::jsonb)
                                 from pipeline.university_runs u join catalogue.providers p on p.id = u.provider_id
                                where u.id = any(r.run_ids || r.joined_run_ids))) j$n1$
  ]);
