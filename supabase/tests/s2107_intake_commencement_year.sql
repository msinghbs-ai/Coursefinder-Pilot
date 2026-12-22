-- CF-247 s2107 intake commencement year and Admit now re-proof (COORD-S1 release 94 §2; S3-Build QA-9 draft), rolled back.
-- The Flinders fill of release 94 §2 is found by its evidence id prefix (c8315c48, the copy printing "Commencement Semester 1, 2026"); the
-- course's newer bound copy prints "Semester 1, 2027". Every change is planted inside a sub-block that is rolled back.
--   (1) the helper reads the years printed next to the planned term only; navigation years and undated terms give none;
--   (2) the gate holds the fill on the old copy (TARGET_YEAR_NOT_COMMENCEMENT) and passes the year on the newer copy, with no day invented;
--   (3) Admit now re-proves the value from the newer bound copy: the row takes the newer evidence, the value is unchanged, and a re-proof
--       receipt keeps the previous evidence and the fill's own receipt;
--   (4) with only the old copy bound, the value is held NOT_PROVED_BY_CURRENT_EVIDENCE and nothing changes or is receipted;
--   (5) a manually locked course is not re-proved or held.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare iid uuid; cid uuid; pv uuid; old_ev uuid; new_ev uuid; yr int; sd date; per text[]; pq text; fams text[]; g jsonb; v jsonb; n_rc int; last_ev bigint; rc jsonb;
begin
  -- (1) the helper
  if security.intake_commencement_years_v1('Applications for 2026 Now open. Commencement Semester 1, 2026.', array['semester 1']) <> array[2026] then
    raise exception '(1) the 2026 commencement wording is not read as 2026'; end if;
  if security.intake_commencement_years_v1('International Course Guide 2027. Commencement Semester 1, 2026.', array['semester 1']) <> array[2026] then
    raise exception '(1) a navigation year was read as the commencement year'; end if;
  if cardinality(security.intake_commencement_years_v1('International Course Guide 2027. Commencement Semester 1.', array['semester 1'])) <> 0 then
    raise exception '(1) an undated term was given a year'; end if;
  if security.intake_commencement_years_v1('Starts 2027 Semester 1; Semester 2, 2026 is full', array['semester 1']) <> array[2027] then
    raise exception '(1) another term''s year was taken'; end if;

  -- the Flinders fill
  select i.id, i.course_id, c.provider_id, i.evidence_id, i.intake_year, i.start_date, d.periods, d.page_quote
    into iid, cid, pv, old_ev, yr, sd, per, pq
    from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id join pipeline.course_intake_dates d on d.intake_id = i.id
   where i.evidence_id::text like 'c8315c48%' and i.status = 'active' and d.outcome = 'filled' limit 1;
  if iid is null then raise exception 'test setup: the release 94 §2 fill was not found'; end if;
  select g2.evidence_id into new_ev from pipeline.coverage_course_pages g2 where g2.course_id = cid and g2.status = 'bound';
  if new_ev is null or new_ev = old_ev then raise exception 'test setup: the course is not bound to a newer copy'; end if;
  fams := array(select distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '') from security.calendar_dated_periods_v2(pv) s
                 where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$');

  -- (2) the gate
  g := security.intake_fill_gate_v2(iid, per, pq, null, false, fams, yr);
  if g->>'hold' is distinct from 'TARGET_YEAR_NOT_COMMENCEMENT' then raise exception '(2) the old copy was not held on the commencement year: %', g; end if;
  begin
    update catalogue.course_intakes set evidence_id = new_ev where id = iid;
    g := security.intake_fill_gate_v2(iid, per, security.intake_page_wording_v1(cid, new_ev, (select e.source_url from pipeline.evidence_artifacts e where e.id = new_ev)), null, false, fams, yr);
    if g ? 'hold' then raise exception '(2) the newer copy did not pass: %', g; end if;
    raise exception 's2107-undo';
  exception when raise_exception then if sqlerrm <> 's2107-undo' then raise; end if;
  end;

  -- (3) Admit now re-proves from the newer bound copy
  begin
    select max(e.id) into last_ev from pipeline.course_intake_date_events e where e.intake_id = iid;
    v := security.admit_now_intakes_v1(pv, array[cid], gen_random_uuid(), null);
    if (select evidence_id from catalogue.course_intakes where id = iid) is distinct from new_ev then raise exception '(3) the row did not take the newer evidence: %', v; end if;
    if (select (intake_year, start_date) from catalogue.course_intakes where id = iid) is distinct from (yr, sd) then raise exception '(3) the value changed'; end if;
    select e.detail into rc from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof' and e.target = iid::text order by e.id desc limit 1;
    if rc is null then raise exception '(3) no re-proof receipt: %', v; end if;
    if rc #>> '{before,evidence_id}' is distinct from old_ev::text or (rc #>> '{before,intake_date_event}')::bigint is distinct from last_ev
       or rc #>> '{after,evidence_id}' is distinct from new_ev::text then
      raise exception '(3) the re-proof receipt does not keep the previous evidence and receipt: %', rc; end if;
    if exists (select 1 from pipeline.course_intake_date_events e where e.intake_id = iid and e.id <= last_ev and e.id = last_ev) is not true then
      raise exception '(3) the fill''s own receipt is gone'; end if;
    if coalesce((v #>> '{held,NOT_PROVED_BY_CURRENT_EVIDENCE}')::int, 0) <> 0 then raise exception '(3) the re-proved value was held: %', v; end if;
    raise exception 's2107-undo';
  exception when raise_exception then if sqlerrm <> 's2107-undo' then raise; end if;
  end;

  -- (4) with only the old copy bound, the value is held and nothing changes
  begin
    update pipeline.coverage_course_pages set evidence_id = old_ev where course_id = cid;
    select count(*) into n_rc from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof';
    v := security.admit_now_intakes_v1(pv, array[cid], gen_random_uuid(), null);
    if coalesce((v #>> '{held,NOT_PROVED_BY_CURRENT_EVIDENCE}')::int, 0) < 1 then raise exception '(4) the unproved value was not held: %', v; end if;
    if coalesce((v->>'unchanged')::int, 0) <> 0 then raise exception '(4) the unproved value was counted unchanged: %', v; end if;
    if (select (evidence_id, intake_year, start_date) from catalogue.course_intakes where id = iid) is distinct from (old_ev, yr, sd) then raise exception '(4) the row changed'; end if;
    if (select count(*) from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof') <> n_rc then raise exception '(4) a re-proof receipt was written'; end if;
    raise exception 's2107-undo';
  exception when raise_exception then if sqlerrm <> 's2107-undo' then raise; end if;
  end;

  -- (5) a manually locked course is not re-proved or held
  begin
    insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', cid, 'intakes', 'value');
    select count(*) into n_rc from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof';
    v := security.admit_now_intakes_v1(pv, array[cid], gen_random_uuid(), null);
    if (select evidence_id from catalogue.course_intakes where id = iid) is distinct from old_ev then raise exception '(5) a locked row was re-proved'; end if;
    if (select count(*) from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof') <> n_rc then raise exception '(5) a locked row was receipted'; end if;
    if coalesce((v #>> '{held,NOT_PROVED_BY_CURRENT_EVIDENCE}')::int, 0) <> 0 then raise exception '(5) a locked row was held: %', v; end if;
    raise exception 's2107-undo';
  exception when raise_exception then if sqlerrm <> 's2107-undo' then raise; end if;
  end;

  raise exception 'CF-DBTEST-PASSED s2107: commencement years read next to the planned term only; the 2026 copy is held and the newer copy passes; Admit now re-proves with a receipt keeping the old one; an unproved value is held, never unchanged; a lock is respected';
end $t$;
