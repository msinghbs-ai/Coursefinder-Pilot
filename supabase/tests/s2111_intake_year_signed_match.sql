-- CF-247 s2111 intake commencement year from the signed match only, and the Admit now re-proof loop (COORD-S1 release 96 item 1, release 97 §1; S3-Build
-- QA-10 07:12 on s2107), rolled back. The Flinders fill of release 94 §2 is found by its evidence id prefix (c8315c48, the older copy printing
-- "Commencement Semester 1, 2026"); the course is bound to a newer copy. Every change is planted inside a sub-block that is rolled back.
--   (1) the year proof: a signed match printing the target next to the term proves it; the wording only refuses; the two fee sentences and the
--       same distractor in a deadline sentence are ambiguous; another year alone is not the commencement year; an undated term is undated;
--   (2) the gate: the older copy is held, the QA-10 wordings on the newer copy are held, the newer copy's own wording passes (calendar rule);
--   (3) re-proof control: the newer bound copy re-proves the equal value (day included) with a receipt keeping the previous one;
--   (4) a changed calendar day within the same term is held, with no receipt and no change;
--   (5) an absent binding is held: no substitution of the row's own evidence, no receipt, no change;
--   (6) an older bound copy never replaces newer row evidence: held, no receipt, no change;
--   (7) an existing fill and a fill just written by this unit on one course: only the existing row gets one re-proof; its fill receipt survives;
--   (8) a manually locked course is not re-proved or held.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare iid uuid; cid uuid; pv uuid; old_ev uuid; new_ev uuid; new_url text; yr int; sd date; per text[]; pq text; fams text[]; g jsonb; v jsonb;
        n_rc int; last_ev bigint; rc jsonb; p jsonb; jid uuid; uid uuid; n_ev int;
begin
  -- (1) the year proof
  p := security.intake_commencement_year_proof_v1('[]'::jsonb, 'Commencement Semester 1, 2026. Tuition fees Semester 1, 2027', array['semester 1'], 2027);
  if p->>'hold' is distinct from 'TARGET_YEAR_AMBIGUOUS' then raise exception '(1) the two fee sentences proved 2027: %', p; end if;
  p := security.intake_commencement_year_proof_v1('[]'::jsonb, 'Commencement Semester 1, 2026. Tuition fees Semester 1, 2027', array['semester 1'], 2026);
  if p->>'hold' is distinct from 'TARGET_YEAR_AMBIGUOUS' then raise exception '(1) the two fee sentences proved 2026: %', p; end if;
  p := security.intake_commencement_year_proof_v1('[]'::jsonb, 'Commencement Semester 1, 2026. Applications for Semester 1, 2027 close 30 November 2026.', array['semester 1'], 2027);
  if p->>'hold' is distinct from 'TARGET_YEAR_AMBIGUOUS' then raise exception '(1) the deadline distractor proved 2027: %', p; end if;
  p := security.intake_commencement_year_proof_v1('[]'::jsonb, 'International Course Guide 2027. Commencement Semester 1, 2026.', array['semester 1'], 2027);
  if p->>'hold' is distinct from 'TARGET_YEAR_NOT_COMMENCEMENT' then raise exception '(1) another commencement year was not refused: %', p; end if;
  p := security.intake_commencement_year_proof_v1('[{"period":"Semester 1","quote":"Commencement Semester 1, 2027"}]'::jsonb, null, array['semester 1'], 2027);
  if p->>'basis' is distinct from 'signed_match' or p ? 'hold' then raise exception '(1) the signed match did not prove 2027: %', p; end if;
  p := security.intake_commencement_year_proof_v1('[{"period":"Semester 1","quote":"Commencement Semester 1, 2027"}]'::jsonb, 'Tuition fees Semester 1, 2026', array['semester 1'], 2027);
  if p->>'hold' is distinct from 'TARGET_YEAR_AMBIGUOUS' then raise exception '(1) a signed match with a contrary wording year was not ambiguous: %', p; end if;
  p := security.intake_commencement_year_proof_v1('[{"period":"Semester 1","quote":"Commencement Semester 1, 2026"}]'::jsonb, null, array['semester 1'], 2027);
  if p->>'hold' is distinct from 'TARGET_YEAR_NOT_COMMENCEMENT' then raise exception '(1) a signed other year was not refused: %', p; end if;
  p := security.intake_commencement_year_proof_v1('[{"period":"Semester 2","quote":"Semester 2, 2026"},{"period":"Semester 1","quote":"Start date First Semester"}]'::jsonb,
                                                  'Commencement Semester 1.', array['semester 1'], 2027);
  if p->>'basis' is distinct from 'undated' or p ? 'hold' then raise exception '(1) an undated term (another term dated) was not undated: %', p; end if;
  -- a fact whose year comes from elsewhere on the page (year_basis page, a fee heading) does not date the term: the wording still refuses
  p := security.intake_commencement_year_proof_v1('[{"period":"Semester 1","quote":"Start date First Semester","year":2027,"year_basis":"page","year_quote":"The fees for 2027 are"}]'::jsonb,
                                                  'Commencement Semester 1, 2026.', array['semester 1'], 2027);
  if p->>'hold' is distinct from 'TARGET_YEAR_NOT_COMMENCEMENT' then raise exception '(1) a fee-heading year proved a dated term: %', p; end if;
  p := security.intake_commencement_year_proof_v1('[{"period":"Semester 1","quote":"Start date First Semester","year":2027,"year_basis":"page","year_quote":"The fees for 2027 are"}]'::jsonb,
                                                  null, array['semester 1'], 2027);
  if p->>'basis' is distinct from 'undated' then raise exception '(1) a fee-heading year was taken as a signed match: %', p; end if;
  p := security.intake_commencement_year_proof_v1(null, null, array['semester 1'], 2027);
  if p->>'basis' is distinct from 'undated' then raise exception '(1) no facts and no wording was not undated: %', p; end if;

  -- the Flinders fill
  select i.id, i.course_id, c.provider_id, i.evidence_id, i.intake_year, i.start_date, d.periods, d.page_quote
    into iid, cid, pv, old_ev, yr, sd, per, pq
    from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id join pipeline.course_intake_dates d on d.intake_id = i.id
   where i.evidence_id::text like 'c8315c48%' and i.status = 'active' and d.outcome = 'filled' limit 1;
  if iid is null then raise exception 'test setup: the release 94 §2 fill was not found'; end if;
  select g2.evidence_id, e.source_url into new_ev, new_url from pipeline.coverage_course_pages g2 join pipeline.evidence_artifacts e on e.id = g2.evidence_id
   where g2.course_id = cid and g2.status = 'bound';
  if new_ev is null or new_ev = old_ev then raise exception 'test setup: the course is not bound to a newer copy'; end if;
  if (select coalesce(e.captured_at, e.created_at) from pipeline.evidence_artifacts e where e.id = old_ev)
     >= (select coalesce(e.captured_at, e.created_at) from pipeline.evidence_artifacts e where e.id = new_ev) then
    raise exception 'test setup: the bound copy is not newer than the fill''s evidence'; end if;
  if (select count(distinct s.on_date) from security.calendar_dated_periods_v2(pv) s
       where s.kind = 'start' and s.year = yr and regexp_replace(lower(btrim(s.period)), '[ _-]+', ' ', 'g') = any (per)) <> 1 then
    raise exception 'test setup: the approved calendar does not give one start date for the fill''s term'; end if;
  fams := array(select distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '') from security.calendar_dated_periods_v2(pv) s
                 where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$');

  -- (2) the gate
  g := security.intake_fill_gate_v2(iid, per, pq, null, false, fams, yr);
  if g->>'hold' is distinct from 'TARGET_YEAR_NOT_COMMENCEMENT' then raise exception '(2) the older copy was not held on the commencement year: %', g; end if;
  begin
    update catalogue.course_intakes set evidence_id = new_ev where id = iid;
    g := security.intake_fill_gate_v2(iid, per, 'Commencement Semester 1, 2026. Tuition fees Semester 1, 2027', null, false, fams, yr);
    if g->>'hold' is distinct from 'TARGET_YEAR_AMBIGUOUS' then raise exception '(2) the two fee sentences passed the gate: %', g; end if;
    g := security.intake_fill_gate_v2(iid, per, 'Commencement Semester 1, 2026. Applications for Semester 1, 2027 close 30 November 2026.', null, false, fams, yr);
    if g->>'hold' is distinct from 'TARGET_YEAR_AMBIGUOUS' then raise exception '(2) the deadline distractor passed the gate: %', g; end if;
    g := security.intake_fill_gate_v2(iid, per, security.intake_page_wording_v1(cid, new_ev, new_url), null, false, fams, yr);
    if g ? 'hold' then raise exception '(2) the newer copy did not pass: %', g; end if;
    raise exception 's2111-undo';
  exception when raise_exception then if sqlerrm <> 's2111-undo' then raise; end if;
  end;

  -- (3) control: the newer bound copy re-proves the equal value, day included
  begin
    select max(e.id) into last_ev from pipeline.course_intake_date_events e where e.intake_id = iid;
    v := security.admit_now_intakes_v1(pv, array[cid], gen_random_uuid(), null);
    if (select evidence_id from catalogue.course_intakes where id = iid) is distinct from new_ev then raise exception '(3) the row did not take the newer evidence: %', v; end if;
    if (select (intake_year, start_date) from catalogue.course_intakes where id = iid) is distinct from (yr, sd) then raise exception '(3) the value changed'; end if;
    select e.detail into rc from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof' and e.target = iid::text order by e.id desc limit 1;
    if rc is null then raise exception '(3) no re-proof receipt: %', v; end if;
    if rc #>> '{before,evidence_id}' is distinct from old_ev::text or (rc #>> '{before,intake_date_event}')::bigint is distinct from last_ev
       or rc #>> '{after,evidence_id}' is distinct from new_ev::text or rc #>> '{calendar,start_date}' is distinct from sd::text then
      raise exception '(3) the re-proof receipt does not keep the previous evidence, receipt and calendar result: %', rc; end if;
    if not exists (select 1 from pipeline.course_intake_date_events e where e.id = last_ev) then raise exception '(3) the fill''s own receipt is gone'; end if;
    if coalesce((v #>> '{held,NOT_PROVED_BY_CURRENT_EVIDENCE}')::int, 0) <> 0 then raise exception '(3) the re-proved value was held: %', v; end if;
    raise exception 's2111-undo';
  exception when raise_exception then if sqlerrm <> 's2111-undo' then raise; end if;
  end;

  -- (4) a changed calendar day within the same term
  begin
    update catalogue.course_intakes set start_date = sd + 1 where id = iid;
    select count(*) into n_rc from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof';
    v := security.admit_now_intakes_v1(pv, array[cid], gen_random_uuid(), null);
    if coalesce((v #>> '{held,NOT_PROVED_BY_CURRENT_EVIDENCE}')::int, 0) < 1 then raise exception '(4) a changed day was not held: %', v; end if;
    if coalesce((v->>'unchanged')::int, 0) <> 0 then raise exception '(4) a changed day was counted unchanged: %', v; end if;
    if (select (evidence_id, intake_year, start_date) from catalogue.course_intakes where id = iid) is distinct from (old_ev, yr, sd + 1) then raise exception '(4) the row changed'; end if;
    if (select count(*) from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof') <> n_rc then raise exception '(4) a re-proof receipt was written'; end if;
    raise exception 's2111-undo';
  exception when raise_exception then if sqlerrm <> 's2111-undo' then raise; end if;
  end;

  -- (5) an absent binding: no substitution of the row's own evidence
  begin
    delete from pipeline.coverage_course_pages where course_id = cid;
    update catalogue.course_intakes set evidence_id = new_ev where id = iid;  -- even evidence that would prove it is not used without a binding
    select count(*) into n_rc from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof';
    v := security.admit_now_intakes_v1(pv, array[cid], gen_random_uuid(), null);
    if coalesce((v #>> '{held,NOT_PROVED_BY_CURRENT_EVIDENCE}')::int, 0) < 1 then raise exception '(5) an unbound value was not held: %', v; end if;
    if coalesce((v->>'unchanged')::int, 0) <> 0 then raise exception '(5) an unbound value was counted unchanged: %', v; end if;
    if (select (evidence_id, intake_year, start_date) from catalogue.course_intakes where id = iid) is distinct from (new_ev, yr, sd) then raise exception '(5) the row changed'; end if;
    if (select count(*) from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof') <> n_rc then raise exception '(5) a re-proof receipt was written'; end if;
    raise exception 's2111-undo';
  exception when raise_exception then if sqlerrm <> 's2111-undo' then raise; end if;
  end;

  -- (6) an older bound copy never replaces newer row evidence
  begin
    update catalogue.course_intakes set evidence_id = new_ev where id = iid;
    update pipeline.coverage_course_pages set evidence_id = old_ev where course_id = cid;
    select count(*) into n_rc from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof';
    v := security.admit_now_intakes_v1(pv, array[cid], gen_random_uuid(), null);
    if coalesce((v #>> '{held,NOT_PROVED_BY_CURRENT_EVIDENCE}')::int, 0) < 1 then raise exception '(6) an older replacement was not held: %', v; end if;
    if (select evidence_id from catalogue.course_intakes where id = iid) is distinct from new_ev then raise exception '(6) the older copy replaced the row''s evidence'; end if;
    if (select count(*) from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof') <> n_rc then raise exception '(6) a re-proof receipt was written'; end if;
    raise exception 's2111-undo';
  exception when raise_exception then if sqlerrm <> 's2111-undo' then raise; end if;
  end;

  -- (7) an existing fill and a fill just written by this unit on one course
  begin
    select max(e.id) into last_ev from pipeline.course_intake_date_events e where e.intake_id = iid;
    insert into catalogue.course_intakes (id, course_id, intake_year, intake_label, start_date, status, evidence_id)
    values (gen_random_uuid(), cid, yr, 's2111 planted', sd, 'active', new_ev) returning id into jid;
    insert into pipeline.course_intake_dates (intake_id, course_id, provider_id, outcome, periods) values (jid, cid, pv, 'filled', per);
    insert into pipeline.admit_now_units (provider_id, fields, course_ids, detail) values (pv, array['intakes'], array[cid], jsonb_build_object('intake_rows', jsonb_build_array(jid)))
    returning id into uid;
    v := security.admit_now_intakes_v1(pv, array[cid], uid, null);
    select count(*) into n_ev from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof' and e.detail->>'unit' = uid::text;
    if n_ev <> 1 then raise exception '(7) expected exactly one re-proof receipt for this unit, found %: %', n_ev, v; end if;
    if exists (select 1 from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof' and e.target = jid::text) then
      raise exception '(7) the row this unit just wrote was re-proved'; end if;
    if not exists (select 1 from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof' and e.target = iid::text and e.detail->>'unit' = uid::text) then
      raise exception '(7) the existing eligible row was not re-proved'; end if;
    if not exists (select 1 from pipeline.course_intake_date_events e where e.id = last_ev and e.intake_id = iid) then raise exception '(7) the existing row''s fill receipt is gone'; end if;
    raise exception 's2111-undo';
  exception when raise_exception then if sqlerrm <> 's2111-undo' then raise; end if;
  end;

  -- (8) a manually locked course is not re-proved or held
  begin
    insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', cid, 'intakes', 'value');
    select count(*) into n_rc from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof';
    v := security.admit_now_intakes_v1(pv, array[cid], gen_random_uuid(), null);
    if (select evidence_id from catalogue.course_intakes where id = iid) is distinct from old_ev then raise exception '(8) a locked row was re-proved'; end if;
    if (select count(*) from pipeline.admin_control_events e where e.action = 'admit_now_intake_reproof') <> n_rc then raise exception '(8) a locked row was receipted'; end if;
    if coalesce((v #>> '{held,NOT_PROVED_BY_CURRENT_EVIDENCE}')::int, 0) <> 0 then raise exception '(8) a locked row was held: %', v; end if;
    raise exception 's2111-undo';
  exception when raise_exception then if sqlerrm <> 's2111-undo' then raise; end if;
  end;

  raise exception 'CF-DBTEST-PASSED s2111: the commencement year is proved only by a signed match (wording refuses other and ambiguous years); re-proof only of eligible ids on a current, newer binding with the calendar day equal; held otherwise with no receipt or change; lock respected';
end $t$;
