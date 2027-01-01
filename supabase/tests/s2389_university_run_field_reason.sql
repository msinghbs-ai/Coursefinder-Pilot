-- CF-247 s2389 UniversityRun-FieldReason, rolled back.
--   A finished unit of a whole university whose run skipped fees and starts is settled again by the changed step:
--   (1) each skipped field comes back with the run's own reason and the number of active courses, and the report of the bundle shows it; nothing is filled;
--   (2) a unit whose run did read keeps its counts as they were, and no reason in it stands without a number;
--   (3) the preview names a field that is not proved on the confirmed build as not_ready, still asks for it, and names nothing when all are proved.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare u record; r jsonb; s jsonb; p jsonb; v_all bigint; f text; v_build text := security.reader_build_intended_v1()->>'build'; v_prov uuid; v_ok uuid; v_ver integer; n integer := 0; v_run record;
begin
  -- (1) the newest settled unit whose run skipped both fields
  select x.id, x.provider_id, x.counts, b.id bundle into u from pipeline.admit_now_units x join pipeline.university_runs g on g.id::text = x.detail->>'read_run'
    join pipeline.admit_now_request_units ru on ru.unit_id = x.id join pipeline.admit_now_bundles b on ru.request_id = any (b.request_ids)
   where x.course_ids is null and x.fields @> array['fees', 'intakes'] and g.stage_state->'skipped' ? 'fees' and g.stage_state->'skipped' ? 'intakes' order by x.created_at desc limit 1;
  if u.id is null then raise exception 'test setup: no unit whose run skipped fees and starts'; end if;
  select count(*) into v_all from catalogue.courses c where c.provider_id = u.provider_id and c.lifecycle_status = 'active';
  r := security.admit_now_read_v1(u.id);
  foreach f in array array['fees', 'intakes'] loop
    if (r #>> array['counts', f, 'held', 'NOT_READ_NOT_BOUND_TO_BUILD'])::bigint is distinct from v_all then raise exception '(1) % says %', f, r #> array['counts', f]; end if;
    if (r #>> array['counts', f, 'filled'])::integer <> 0 or (r #>> array['counts', f, 'read'])::integer <> 0 then raise exception '(1) % counts a reading', f; end if;
  end loop;
  if r #>> '{detail,read_skipped,fees}' not like 'NOT_BOUND_TO_BUILD%' then raise exception '(1) the run''s own words are missing: %', r->'detail'; end if;
  update pipeline.admit_now_units set counts = coalesce(counts, '{}'::jsonb) || (r->'counts') where id = u.id;
  s := public.admit_now_university_status_v1(u.bundle);
  if (s #>> '{fields,fees,held,NOT_READ_NOT_BOUND_TO_BUILD}')::numeric is distinct from v_all then raise exception '(1) the report does not show it: %', s->'fields'->'fees'; end if;

  -- (2) units whose run read: the same counts but for reasons without a number
  for v_run in select x.id, x.counts from pipeline.admit_now_units x join pipeline.university_runs g on g.id::text = x.detail->>'read_run'
                where x.state = 'done' and x.fields && array['fees', 'intakes'] and pg_input_is_valid(x.detail->>'read_cycle', 'uuid') and coalesce(g.stage_state->'skipped', '{}'::jsonb) = '{}'::jsonb order by x.created_at desc limit 3 loop
    r := security.admit_now_read_v1(v_run.id);
    if exists (select 1 from jsonb_each(r->'counts') c, jsonb_each(c.value->'held') h where jsonb_typeof(h.value) <> 'number') then raise exception '(2) a reason without a number: %', r->'counts'; end if;
    if exists (select 1 from jsonb_each(r->'counts') c, jsonb_each(c.value->'held') h where h.key like 'NOT_READ_%') then raise exception '(2) a field that was read says not read: %', r->'counts'; end if;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'test setup: no unit whose run read'; end if;

  -- (3) the preview
  select m.provider_id into v_ok from pipeline.mapping_module_state m join catalogue.providers pr on pr.id = m.provider_id and pr.lifecycle_status = 'active'
   where m.module = 'fees' and m.active_version is not null and security.mdg_cycle_module_plan_v1(m.provider_id, v_build)->'skipped' = '{}'::jsonb order by m.provider_id limit 1;
  if v_ok is null then raise exception 'test setup: no university with both fields proved'; end if;
  p := public.svc_admit_now_university_v1('uniadmit', v_ok, true);
  if p->'not_ready' <> '[]'::jsonb or not (p->'university_fields') ? 'fees' then raise exception '(3) all proved, and the preview says %', p; end if;
  select active_version into v_ver from pipeline.mapping_module_state where provider_id = v_ok and module = 'fees';
  delete from pipeline.mapping_module_qualifications q where q.provider_id = v_ok and q.version = v_ver and q.module = 'fees' and q.reader_build = v_build;
  update pipeline.uni_adapter_mapping_versions set qualification = coalesce(qualification, '{}'::jsonb) || jsonb_build_object('reader_build', repeat('0', 12)) where provider_id = v_ok and version = v_ver;
  p := public.svc_admit_now_university_v1('uniadmit', v_ok, true);
  if not exists (select 1 from jsonb_array_elements(p->'not_ready') k where k->>'field' = 'fees' and k->>'why' like 'NOT_BOUND_TO_BUILD%') or not (p->'university_fields') ? 'fees' then raise exception '(3) not proved, and the preview says %', p; end if;
  raise exception 'CF-DBTEST-PASSED s2389: % courses named as not read for two fields, in the unit and in the report; % units that read are unchanged in kind; the preview names an unproved field', v_all, n;
end $t$;
