-- CF-247 s2111 intake commencement year and Admit now re-proof (COORD-S1 release 96 §1; S3-Build QA-10 21 Dec 07:12 on s2107), rolled back.
-- The Flinders fill of release 94 §2 is found by its evidence id prefix (c8315c48, the copy printing "Commencement Semester 1, 2026"); the
-- course's newer bound copy prints "Semester 1, 2027". Every change is planted inside a sub-block that is rolled back.
--   (1) the helper: commencement statements only (configured start words, no skip words); a fee line, a deadline line and an undated term give
--       no year; one statement giving the term two years is ambiguous;
--   (2) the gate: the stored wording holds TARGET_YEAR_NOT_COMMENCEMENT; the two fee sentences and the deadline distractor hold
--       TARGET_YEAR_NOT_COMMENCEMENT for 2027; an ambiguous statement holds TARGET_YEAR_AMBIGUOUS; a 2027 commencement statement passes;
--   (3) Admit now re-proves from the newer bound copy (one receipt keeping the previous evidence and the fill's own receipt);
--   (4) refusals with no change and no receipt: only the old copy bound (NOT_PROVED_BY_CURRENT_EVIDENCE, never unchanged); no binding
--       (NO_CURRENT_BINDING); an older replacement (BOUND_EVIDENCE_NOT_NEWER); a changed day in the same term (CALENDAR_DATE_DIFFERS);
--   (5) an existing fill and a just-written fill on one course: only the existing row is re-proved, once;
--   (6) a manually locked course is not re-proved or held.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare iid uuid; cid uuid; pv uuid; old_ev uuid; new_ev uuid; yr int; sd date; per text[]; pq text; fams text[]; g jsonb; v jsonb; n_rc int; last_ev bigint; rc jsonb;
        k text; jid uuid; uid uuid; hc jsonb;
begin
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

  -- (1) the helper, with the university's own start and skip words
  hc := jsonb_build_object(
    'Applications for 2026 Now open. Commencement Semester 1, 2026.', '{"years": [2026], "ambiguous": false}'::jsonb,
    'Commencement Semester 1, 2026. Tuition fees Semester 1, 2027', '{"years": [2026], "ambiguous": false}'::jsonb,
    'Commencement Semester 1. 2027 Semester 1 fees', '{"years": [], "ambiguous": false}'::jsonb,
    'Commencement Semester 1, 2026. Applications close Semester 1, 2027', '{"years": [2026], "ambiguous": false}'::jsonb,
    'International Course Guide 2027. Commencement Semester 1.', '{"years": [], "ambiguous": false}'::jsonb,
    'Commencement 2026 Semester 1, 2027', '{"years": [2026, 2027], "ambiguous": true}'::jsonb,
    'Starts 2027 Semester 1; Semester 2, 2026 is full', '{"years": [2027], "ambiguous": false}'::jsonb);
  for k in select jsonb_object_keys(hc) loop
    if security.intake_commencement_years_v2(pv, k, per) is distinct from hc->k then
      raise exception '(1) % read as % (expected %)', k, security.intake_commencement_years_v2(pv, k, per), hc->k; end if;
  end loop;

  -- (2) the gate
  g := security.intake_fill_gate_v2(iid, per, pq, null, false, fams, yr);
  if g->>'hold' is distinct from 'TARGET_YEAR_NOT_COMMENCEMENT' then raise exception '(2) the stored wording was not held on the commencement year: %', g; end if;
  foreach k in array array['Commencement Semester 1, 2026. Tuition fees Semester 1, 2027', 'Commencement Semester 1, 2026. 2027 Semester 1 fees',
                           'Commencement Semester 1, 2026. Applications close Semester 1, 2027'] loop
    g := security.intake_fill_gate_v2(iid, per, k, null, false, fams, yr);
    if g->>'hold' is distinct from 'TARGET_YEAR_NOT_COMMENCEMENT' then raise exception '(2) % was not held: %', k, g; end if;
  end loop;
  g := security.intake_fill_gate_v2(iid, per, 'Commencement 2026 Semester 1, 2027', null, false, fams, yr);
  if g->>'hold' is distinct from 'TARGET_YEAR_AMBIGUOUS' then raise exception '(2) the ambiguous statement was not held: %', g; end if;
  g := security.intake_fill_gate_v2(iid, per, 'Commencement Semester 1, 2027. Tuition fees Semester 1, 2026', null, false, fams, yr);
  if g ? 'hold' then raise exception '(2) a 2027 commencement statement did not pass: %', g; end if;

  -- (3) Admit now re-proves from the newer bound copy
  begin
    select max(e.id) into last_ev from pipeline.course_intake_date_events e where e.intake_id = iid;
    uid := gen_random_uuid();
    v := security.admit_now_intakes_v1(pv, array[cid], uid, null);
    if (select evidence_id from catalogue.course_intakes where id = iid) is distinct from new_ev then raise exception '(3) the row did not take the newer evidence: %', v; end if;
    if (select (intake_year, start_date) from catalogue.course_intakes where id = iid) is distinct from (yr, sd) then raise exception '(3) the value changed'; end if;
    if (select count(*) from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof' and e.target = iid::text and e.detail->>'unit' = uid::text) <> 1 then
      raise exception '(3) not exactly one re-proof receipt: %', v; end if;
    select e.detail into rc from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof' and e.target = iid::text order by e.id desc limit 1;
    if rc #>> '{before,evidence_id}' is distinct from old_ev::text or (rc #>> '{before,intake_date_event}')::bigint is distinct from last_ev
       or rc #>> '{after,evidence_id}' is distinct from new_ev::text then
      raise exception '(3) the re-proof receipt does not keep the previous evidence and receipt: %', rc; end if;
    raise exception 's2111-undo';
  exception when raise_exception then if sqlerrm <> 's2111-undo' then raise; end if;
  end;

  -- (4) refusals: nothing changes and nothing is receipted
  select count(*) into n_rc from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof';
  foreach k in array array['old_copy_bound', 'no_binding', 'older_replacement', 'changed_day'] loop
    begin
      if k = 'old_copy_bound' then update pipeline.coverage_course_pages set evidence_id = old_ev where course_id = cid;
      elsif k = 'no_binding' then delete from pipeline.coverage_course_pages where course_id = cid;
      elsif k = 'older_replacement' then
        update catalogue.course_intakes set evidence_id = new_ev where id = iid;
        update pipeline.coverage_course_pages set evidence_id = old_ev where course_id = cid;
      else update catalogue.course_intakes set start_date = sd + 1 where id = iid;
      end if;
      select jsonb_build_object('evidence_id', evidence_id, 'start_date', start_date) into rc from catalogue.course_intakes where id = iid;
      v := security.admit_now_intakes_v1(pv, array[cid], gen_random_uuid(), null);
      if coalesce((v #>> array['held', case k when 'old_copy_bound' then 'NOT_PROVED_BY_CURRENT_EVIDENCE' when 'no_binding' then 'NO_CURRENT_BINDING'
                                              when 'older_replacement' then 'BOUND_EVIDENCE_NOT_NEWER' else 'CALENDAR_DATE_DIFFERS' end])::int, 0) < 1 then
        raise exception '(4) % was not held with its reason: %', k, v; end if;
      if coalesce((v->>'unchanged')::int, 0) <> 0 then raise exception '(4) % was counted unchanged: %', k, v; end if;
      if (select jsonb_build_object('evidence_id', evidence_id, 'start_date', start_date) from catalogue.course_intakes where id = iid) is distinct from rc then
        raise exception '(4) % changed the row', k; end if;
      if (select count(*) from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof') <> n_rc then raise exception '(4) % wrote a re-proof receipt', k; end if;
      raise exception 's2111-undo';
    exception when raise_exception then if sqlerrm <> 's2111-undo' then raise; end if;
    end;
  end loop;

  -- (5) an existing fill and a just-written fill on one course: only the existing row is re-proved, once
  begin
    insert into catalogue.course_intakes (course_id, intake_label, intake_year, start_date, evidence_id, status)
    values (cid, 's2111 fixture', yr, sd, new_ev, 'active') returning id into jid;
    insert into pipeline.course_intake_dates (intake_id, course_id, provider_id, outcome, periods)
    values (jid, cid, pv, 'filled', per);
    insert into pipeline.admit_now_units (provider_id, fields, detail) values (pv, array['intakes'], jsonb_build_object('intake_rows', jsonb_build_array(jid)))
    returning id into uid;
    v := security.admit_now_intakes_v1(pv, array[cid], uid, null);
    if exists (select 1 from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof' and e.target = jid::text) then
      raise exception '(5) the just-written row was re-proved: %', v; end if;
    if (select count(*) from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof' and e.target = iid::text and e.detail->>'unit' = uid::text) <> 1 then
      raise exception '(5) the existing row was not re-proved exactly once: %', v; end if;
    raise exception 's2111-undo';
  exception when raise_exception then if sqlerrm <> 's2111-undo' then raise; end if;
  end;

  -- (6) a manually locked course is not re-proved or held
  begin
    insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', cid, 'intakes', 'value');
    select count(*) into n_rc from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof';
    v := security.admit_now_intakes_v1(pv, array[cid], gen_random_uuid(), null);
    if (select evidence_id from catalogue.course_intakes where id = iid) is distinct from old_ev then raise exception '(6) a locked row was re-proved'; end if;
    if (select count(*) from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof') <> n_rc then raise exception '(6) a locked row was receipted'; end if;
    if coalesce((v #>> '{held,NOT_PROVED_BY_CURRENT_EVIDENCE}')::int, 0) <> 0 then raise exception '(6) a locked row was held: %', v; end if;
    raise exception 's2111-undo';
  exception when raise_exception then if sqlerrm <> 's2111-undo' then raise; end if;
  end;

  raise exception 'CF-DBTEST-PASSED s2111: commencement statements only date the term (fee, deadline and ambiguous lines held); Admit now re-proves the existing row once from a newer binding with the same calendar day; old copy, no binding, older replacement and a changed day are held with no change or receipt; a lock is respected';
end $t$;
