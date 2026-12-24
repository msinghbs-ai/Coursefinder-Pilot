-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, T09). S1-Build numbers and writes the migration.
-- Why: D74 writes a field only from a reading made with that field's active settings version (or one with the same settings). Admit now does not ask. For
-- start dates it asks only whether some version is active (module_not_active); for fees it asks nothing. A reading made with a version that is a draft, or
-- active for another field, can be written.
-- What: both Admit now writers ask the question D74 asks (security.d74_job_mapping_active_v1), for their own field only. Start dates keep the reason
-- module_not_active; the fee writer lists the universities it left out (mapping_version_held).
-- For S1-Build to settle: a crawl_page or reparse job whose record names no version is refused too, as D74 refuses it.
do $patch$
declare
  v_fees text := pg_get_functiondef('security.reader_job_admit_fees_v1(uuid, jsonb)'::regprocedure);
  v_dates text := pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid, jsonb)'::regprocedure);
  a text[] := array[
    E'       and upper(r.output->>''cricos'') = upper(c.course_code)', E'       and security.d74_job_mapping_active_v1(c.provider_id, p_job, ''fees'')  -- read with the fees version that is active\n'
      || E'       and upper(r.output->>''cricos'') = upper(c.course_code)',
    E'jsonb_build_object(''page_fee_year_held'', v_held,', E'jsonb_build_object(''page_fee_year_held'', v_held,\n    ''mapping_version_held'', coalesce((select jsonb_agg(distinct m->>''provider_id'') from pipeline.reader_job_manifests mf\n'
      || E'        cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = ''array'' then mf.mappings else ''[]''::jsonb end) m\n'
      || E'       where mf.job_id = p_job and not security.d74_job_mapping_active_v1((m->>''provider_id'')::uuid, p_job, ''fees'')), ''[]''::jsonb),'];
  b text[] := array['exists (select 1 from pipeline.mapping_module_state m where m.provider_id = c.provider_id and m.module = ''intakes'' and m.active_version is not null) active',
    'security.d74_job_mapping_active_v1(c.provider_id, p_job, ''intakes'') active'];
begin
  for i in 1 .. 2 loop
    if (length(v_fees) - length(replace(v_fees, a[2 * i - 1], ''))) / length(a[2 * i - 1]) <> 1 then raise exception 'reader_job_admit_fees_v1 is not the expected text (%)', i; end if;
    v_fees := replace(v_fees, a[2 * i - 1], a[2 * i]);
  end loop;
  if (length(v_dates) - length(replace(v_dates, b[1], ''))) / length(b[1]) <> 1 then raise exception 'reader_job_admit_intakes_v1 is not the expected text'; end if;
  execute v_fees;
  execute replace(v_dates, b[1], b[2]);
end $patch$;
