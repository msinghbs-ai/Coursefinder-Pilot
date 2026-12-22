-- CF-247 s2132 (COORD-S1 release 117 item 4; S3-FieldConfig UQ 20:57 and Swinburne 22:46), rolled back. A university that has had an mdg cycle
-- admitted, an active intakes version, a finished fields_v1 job of at most 80 results (fixture size) with at least one ok result whose own
-- page carries an active dated intake row of the job's target year for exactly that page's course, and a mapping version of the university
-- that is not its active intakes version (none named; taken from the live store):
--   (1) subset_baseline: security.uni_adapter_mapping_qualify_v2(<university>, <other version>, <job>, …, 'admitted_subset') reports
--       subset.admitted_rows > 0 (before s2132 it was always 0 once a cycle had been admitted);
--   (2) active_self: the same call for the active intakes version reports subset.admitted_rows = 0 (an active version is never its own baseline);
--   (3) admitted_unchanged: baseline 'admitted' for the other version still compares no intake baseline after a cycle (intake_pilot_only 0,
--       intake_agree 0).
-- A missing prerequisite fails the test (s2132-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit

do $t$
declare p uuid; jb uuid; act int; oth int; yr int; res jsonb; n int := 0; ok boolean := false;
begin
  for p, jb, act, yr in
    select ms.provider_id, j.id, ms.active_version,
           coalesce((select (x.output->'fee'->>'year')::int from pipeline.reader_job_item_results x where x.job_id = j.id and x.output->'fee'->>'year' is not null limit 1),
                    extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1)  -- fixed: the function's own target-year rule
      from pipeline.mapping_module_state ms
      join lateral (select j0.id from pipeline.reader_jobs j0
                     where j0.route = 'fields_v1' and j0.state = 'done'
                       and exists (select 1 from pipeline.reader_job_item_results r0 join pipeline.evidence_artifacts e0 on e0.id = r0.evidence_id
                                    join catalogue.courses c0 on c0.id = e0.entity_id and c0.provider_id = ms.provider_id
                                   where r0.job_id = j0.id and r0.status = 'ok')
                       and (select count(*) from pipeline.reader_job_item_results r1 where r1.job_id = j0.id) <= 80  -- fixed: fixture size
                     order by j0.id desc limit 3) j on true  -- fixed: fixture sample size
     where ms.module = 'intakes' and ms.active_version is not null
       and exists (select 1 from pipeline.mdg_cycles y where ms.provider_id = any (y.provider_ids) and y.admitted_at is not null)
       and exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.provider_id = ms.provider_id and v.version <> ms.active_version)
     order by ms.provider_id limit 60  -- fixed: fixture sample size
  loop
    n := n + 1;
    -- a page of the job whose own active dated rows of the target year belong to one course (the identity the baseline keeps)
    if exists (select 1 from pipeline.reader_job_item_results res
                where res.job_id = jb and res.status = 'ok'
                  and (select count(distinct i.course_id) from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.provider_id = p
                        where i.evidence_id = res.evidence_id and i.status = 'active') = 1
                  and (select count(distinct f.course_id) from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id and c.provider_id = p
                        where f.evidence_id = res.evidence_id and f.status = 'active'
                          and f.course_id not in (select i.course_id from catalogue.course_intakes i where i.evidence_id = res.evidence_id and i.status = 'active')) = 0
                  and exists (select 1 from catalogue.course_intakes i where i.evidence_id = res.evidence_id and i.status = 'active'
                                and i.intake_year = yr and i.start_date is not null)) then
      ok := true;
      exit;
    end if;
  end loop;
  if not ok then raise exception 's2132-setup: no university with an admitted cycle, an active intakes version and a small job whose page carries its own dated % rows (looked at %)', yr, n; end if;
  select max(v.version) into oth from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version <> act;

  -- (1) the other version: the job page's own rows are the admitted baseline
  res := security.uni_adapter_mapping_qualify_v2(p, oth, jb, 's2132 test', 'admitted_subset');
  if coalesce((res->'subset'->>'admitted_rows')::int, 0) < 1 then
    raise exception '(1) the admitted_subset baseline after an admitted cycle is still empty: %', res->'subset'; end if;

  -- (2) the active intakes version is never its own baseline
  res := security.uni_adapter_mapping_qualify_v2(p, act, jb, 's2132 test', 'admitted_subset');
  if coalesce((res->'subset'->>'admitted_rows')::int, -1) <> 0 then
    raise exception '(2) the active intakes version was qualified against rows it may have written: %', res->'subset'; end if;

  -- (3) the admitted baseline is unchanged: no intake baseline after a cycle
  res := security.uni_adapter_mapping_qualify_v2(p, oth, jb, 's2132 test', 'admitted');
  if (res->>'intake_pilot_only')::int <> 0 or (res->>'intake_agree')::int <> 0 then
    raise exception '(3) the admitted baseline changed: pilot_only % agree %', res->>'intake_pilot_only', res->>'intake_agree'; end if;

  raise exception 'CF-DBTEST-PASSED s2132 (year %, candidates looked at %, 3 cases)', yr, n;
end $t$;
