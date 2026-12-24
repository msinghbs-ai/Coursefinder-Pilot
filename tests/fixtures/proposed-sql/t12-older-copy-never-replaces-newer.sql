-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, T12). S1-Build numbers and writes the migration.
-- Why: a reading of an older stored copy of a page can replace a fee proved from a newer copy of the same address. D74 has no guard. Admit now compares when
-- the copy was read (read_at), not when it was stored, so reading an old copy again today also wins.
-- What: security.native_fee_admit_v1, the one writer both use, keeps a live fee of the same slot whose evidence is a newer stored copy of the same address,
-- and answers unchanged (newer_copy_kept). Another address, a newer copy, or a live fee with no evidence is judged as today.
-- For S1-Build to settle: rows already wrong are not changed by this (COORD-S1's); whether start dates need the same rule.
do $patch$
declare
  v_def text := pg_get_functiondef('security.native_fee_admit_v1(jsonb, jsonb, text)'::regprocedure);
  a text[] := array[
    E'        if v_newer is not null then\n', E'        if v_same is null and v_newer is null then  -- the live value was proved from a newer stored copy of the same address\n'
      || E'          select x.id into v_newer from catalogue.course_fees x\n'
      || E'            join pipeline.evidence_artifacts live on live.id = x.evidence_id join pipeline.evidence_artifacts mine on mine.id = (r->>''evidence_id'')::uuid\n'
      || E'           where x.course_id = (r->>''course_id'')::uuid and x.status = ''active'' and x.fee_year = (r->>''fee_year'')::int\n'
      || E'             and x.audience = coalesce(r->>''audience'', ''international'') and x.fee_type = coalesce(r->>''fee_type'', ''provider_current_tuition'')\n'
      || E'             and split_part(live.source_url, ''#'', 1) = split_part(mine.source_url, ''#'', 1) and live.created_at > mine.created_at limit 1;\n'
      || E'          v_older := v_newer is not null;\n        end if;\n        if v_newer is not null then\n',
    E'''reason'', ''newer_value_kept''', E'''reason'', case when v_older then ''newer_copy_kept'' else ''newer_value_kept'' end',
    E'v_same := null; v_newer := null;', E'v_same := null; v_newer := null; v_older := false;',
    E'v_newer uuid; v_out jsonb', E'v_newer uuid; v_older boolean; v_out jsonb'];
begin
  for i in 1 .. 4 loop
    if (length(v_def) - length(replace(v_def, a[2 * i - 1], ''))) / length(a[2 * i - 1]) <> 1 then raise exception 'native_fee_admit_v1 is not the expected text (%)', i; end if;
    v_def := replace(v_def, a[2 * i - 1], a[2 * i]);
  end loop;
  execute v_def;
end $patch$;
