-- Guards: CF-247 s2266 D74-ChooserOwnField (COORD-S1, 29 Dec 2026 20:30). Run after s2260 and its own migration in one transaction, then rolled back.
--   (A) every job the chooser offers one tick (its limit is a setting, not changed here) passes the gate of its own field's writer: the writer, asked for no
--       row, does not answer MAPPING_VERSION_NOT_QUALIFIED;
--   (B) nothing the all-module rule offered on the running build is lost: every open pair that rule passes still passes the field's own rule;
--   (C) the chooser writes nothing.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_year int := security.d74_reporting_year_v1(); v_build text := security.reader_build_intended_v1() ->> 'build'; c record; b jsonb; v_n int := 0; v_split int := 0; v_by jsonb := '{}'::jsonb; v_ev bigint; v_ev2 bigint; v_lost int; v_t timestamptz; v_ms int; v_jobs int; v_old int; v_dl int; v_any int;
begin
  select coalesce(max(id), 0) into v_ev from pipeline.admin_control_events;
  v_t := clock_timestamp();
  for c in select x.*, security.d74_job_mapping_qualified_v1(x.provider_id, x.job_id) all_modules from security.d74_extra_candidates_v1(v_year, 100000) x loop
    v_ms := coalesce(v_ms, (extract(epoch from clock_timestamp() - v_t) * 1000)::int);
    b := case c.field when 'deadline' then security.d74_deadline_batch_v1(c.provider_id, c.job_id, v_year, 0, null::uuid[]) when 'duration' then security.d74_duration_batch_v1(c.provider_id, c.job_id, v_year, 0)
                      else security.d74_delivery_batch_v1(c.provider_id, c.job_id, v_year, 0) end;
    if b ->> 'reason' = 'MAPPING_VERSION_NOT_QUALIFIED' then raise exception 's2266 (A): the chooser offers job % for %, which its writer refuses', c.job_id, c.field; end if;
    v_n := v_n + 1; v_by := v_by || jsonb_build_object(c.field, coalesce((v_by ->> c.field)::int, 0) + 1);
    if not c.all_modules then v_split := v_split + 1; end if;
  end loop;
  select coalesce(max(id), 0) into v_ev2 from pipeline.admin_control_events where action = 'pilot_write_v1';
  if v_ev2 > v_ev then raise exception 's2266 (C): a value was written'; end if;
  select count(*), count(*) filter (where old_ok), count(*) filter (where dl_ok), count(*) filter (where any_ok), count(*) filter (where old_ok and not (dl_ok and any_ok)) into v_jobs, v_old, v_dl, v_any, v_lost
    from (select security.d74_job_mapping_qualified_v1(q.pid, q.jid) old_ok,
                 security.d74_job_mapping_qualified_v1(q.pid, q.jid, (select s.module from pipeline.mapping_module_state s where s.provider_id = q.pid and s.module = 'intakes')) dl_ok,
                 exists (select 1 from pipeline.mapping_module_state s where s.provider_id = q.pid and security.d74_job_mapping_qualified_v1(q.pid, q.jid, s.module)) any_ok
            from (select distinct (map->>'provider_id')::uuid pid, r.id jid from pipeline.reader_job_manifests m join pipeline.reader_jobs r on r.id = m.job_id
                    cross join lateral jsonb_array_elements(m.mappings) map where r.state = 'done' and r.route = 'fields_v1' and r.reader_build = v_build and r.finished_at > now() - interval '7 days'
                     and pg_input_is_valid(map->>'provider_id', 'uuid')) q offset 0) z;
  if v_lost <> 0 then raise exception 's2266 (B): % jobs of the running build are lost', v_lost; end if;
  raise exception 'CF-DBTEST-PASSED s2266: % candidates offered % and none refused by its writer; % of them only by the field''s own rule; of % jobs of the running build the all-module rule passes %, closing date %, duration and delivery %, 0 lost; first answer in % ms', v_n, v_by, v_split, v_jobs, v_old, v_dl, v_any, coalesce(v_ms, 0);
end $t$;
