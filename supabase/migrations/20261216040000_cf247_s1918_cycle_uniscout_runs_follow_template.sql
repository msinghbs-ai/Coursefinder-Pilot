-- CF-247 s1918: UniScout runs started by the course page cycle follow the university template, and the cycle starts more than one a tick
-- (fix to s1905). Under the approvals by name of the Platform Admin, 11 Dec 2026 22:56 (item 2: run UniScout on its own for any university without
-- a proven view) and 23:06/23:07. A defect in my own s1905, reported by COORD-S1 12 Dec 02:25; it ships at once. Generic engine work.
--
-- Cause, read live 02:45 AEDT: security.university_run_start_v1 only opens a run in state 'planned'; the callers that schedule runs
-- (workflow_start_tick_v1, admin_ondemand_run_v1) then attach the template with security.workflow_attach_v1, and the dispatcher moves only runs that
-- follow a template. The cycle's UniScout step started runs and never attached them, so 46 runs sat in 'planned' (template null) and none moved;
-- and it started one run a tick, which cannot cover the 948 universities whose proven links wait on the UniScout gate.
-- Change: (1) the cycle attaches each run it starts to the active university.standard template (v3: UniScout first), as workflow_start_tick_v1
-- does; (2) the 46 unattached planned runs are attached now; (3) up to course_cycle.uniscout_starts_per_tick (5) starts a tick, inside the re-point
-- time share, and none while course_cycle.uniscout_max_open_runs (60) template runs are already open, so the dispatcher is not flooded.
-- Replaces: cycle UniScout runs left unattached; one UniScout start a tick
-- Retires: nothing
-- G1: no job. G2: course_cycle.uniscout_starts_per_tick, course_cycle.uniscout_max_open_runs. G3: no consumer object. Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'course_cycle.uniscout_starts_per_tick', 'Course page cycle: UniScout runs started a tick',
        'How many universities without a proven view the cycle starts a UniScout run for in one tick (inside the re-point time share).',
        'number', to_jsonb(5), 1, 50, 'runs', 'Course page cycle', 'security.course_page_cycle_tick_v1', 3938, 'CF-247 s1918 (COORD-S1 12 Dec 02:25)'),
       ('pipeline', 'course_cycle.uniscout_max_open_runs', 'Course page cycle: open university runs before UniScout starts wait',
        'The cycle starts no UniScout run while this many university runs that follow a template are open (not done, failed or refused).',
        'number', to_jsonb(60), 1, 500, 'runs', 'Course page cycle', 'security.course_page_cycle_tick_v1', 3939, 'CF-247 s1918 (COORD-S1 12 Dec 02:25)')
on conflict do nothing;

do $$
declare v_def text; v_n integer; r record; v_att integer := 0;
  a1 text := E'       order by o.rk limit 1\n    loop\n      begin\n'
          || E'        perform security.university_run_start_v1(c.provider_id, v_reason || '': UniScout for a university without a proven view'');\n';
  b1 text := E'       order by o.rk limit v_scout_n  -- CF-247 s1918\n    loop\n'
          || E'      exit when clock_timestamp() >= v_cut\n'
          || E'             or (select count(*) from pipeline.university_runs ur where not ur.sandbox and ur.template_key is not null\n'
          || E'                   and ur.state not in (''done'', ''failed'', ''refused'')) >= v_scout_open;  -- CF-247 s1918\n'
          || E'      begin\n'
          || E'        v_sres := security.university_run_start_v1(c.provider_id, v_reason || '': UniScout for a university without a proven view'');\n'
          || E'        v_srun := coalesce((v_sres->>''run_id'')::uuid, (v_sres->>''run'')::uuid, (v_sres->>''id'')::uuid);\n'
          || E'        -- CF-247 s1918: the run follows the active university template (UniScout first), as workflow_start_tick_v1 attaches it\n'
          || E'        if v_srun is not null then\n'
          || E'          perform security.workflow_attach_v1(v_srun, ''university.standard'', v_reason || '': UniScout run follows the university template'');\n'
          || E'        end if;\n';
  a2 text := E'  v_due integer := 0;';
  b2 text := E'  v_sres jsonb; v_srun uuid;  -- CF-247 s1918\n'
          || E'  v_scout_n integer := greatest(1, least(50, security.pipeline_num_v1(''course_cycle.uniscout_starts_per_tick'', 5)))::integer;  -- CF-247 s1918 (fixed: the setting''s own range)\n'
          || E'  v_scout_open integer := greatest(1, least(500, security.pipeline_num_v1(''course_cycle.uniscout_max_open_runs'', 60)))::integer;  -- CF-247 s1918 (fixed: the setting''s own range)\n'
          || a2;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure) <> 'bcef1d8dbd8810a3bd3ddf73b7ec3156' then
    raise exception 's1918: security.course_page_cycle_tick_v1 is not the expected live body (CF-247 s1917)';
  end if;
  v_def := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, a1, ''))) / length(a1); if v_n <> 1 then raise exception 's1918: UniScout start found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a2, ''))) / length(a2); if v_n <> 1 then raise exception 's1918: declaration found % time(s)', v_n; end if;
  execute replace(replace(v_def, a1, b1), a2, b2);
  if position('CF-247 s1918' in (select prosrc from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure)) = 0 then
    raise exception 's1918: the edit did not take';
  end if;
  -- the runs the cycle started without a template follow it now
  for r in select u.id from pipeline.university_runs u where not u.sandbox and u.state = 'planned' and u.template_key is null order by u.started_at loop
    perform security.workflow_attach_v1(r.id, 'university.standard', 'CF-247 s1918: UniScout run started by the course page cycle without its template');
    v_att := v_att + 1;
  end loop;
  raise notice 's1918: % planned run(s) attached to university.standard', v_att;
end
$$;
