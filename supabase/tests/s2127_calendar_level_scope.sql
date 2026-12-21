-- CF-247 s2127 (COORD-S1 release 115 item 1(a) and 1(b); S3-Build QA HOLDs on #2464 at bd390ecc, 21 Dec 2026 21:20), rolled back. A course whose
-- bound page's newest signed, current, international fields_v1 result holds one intake entry dated from the official calendar (kind month or
-- session, with the calendar scope its configuration declares) and whose in-scope write admits that date, and which both consumers answer for
-- (probed first; none named, taken from the live store). "Entry scope" is the scope stamped on the read's calendar entries; "switched-on scope" is
-- calendar.scope in the university's switched-on intakes version. Each case starts from the course with no active intake row (its rows set
-- inactive, their keys moved aside) and is undone:
--   (1) in_scope: both scopes name the course's own study level code: the dated row is written (control);
--   (2) no_scope: no levels declared anywhere: the dated row is written (unchanged behaviour);
--   (3) out_of_scope: both name another level code: no row with that date; the writer reports calendar_date_dropped calendar_out_of_level_scope;
--   (4) unrecognised: a word that is no study level code: no dated row; calendar_scope_level_unrecognised;
--   (5) scalar_levels / (6) object_levels: levels written as a scalar (the course's own code as a bare string) or an object: malformed, so
--       calendar_scope_level_unrecognised and no dated row (QA HOLD 1);
--   (7) stamp_mismatch: the entry carries an empty scope object while the switched-on scope names another level: no dated row, dropped
--       calendar_out_of_level_scope (QA HOLD 2); (8) stamp_mismatch_month: the same with "<Month> <year>" printed: a month-only row, null day;
--   (9) month_only: out of scope, the entry's quote prints "<Month> <year>": a month-only row (that year and month in its key, no start date), one
--       month_only_insert receipt, no row with the calendar date;
--  (10) gate: the calendar fill gate holds CALENDAR_OUT_OF_LEVEL_SCOPE when the switched-on scope names another level,
--       CALENDAR_SCOPE_LEVEL_UNRECOGNISED for a scalar or an object, and neither for the course's own level;
--  (11) correct: a row written in scope, then its read's scope turned out of scope: security.intake_row_correct_v1 withdraws it with one
--       reversible intake_row_correct receipt keeping the previous row, re-admits nothing dated, publishes, and both consumers answer without the
--       date (consumers.ok true, both date flags false; QA HOLD 7); a second call is refused not_active;
--  (12) correct_no_fault: the row's read is in scope: refused no_fault_proved, the row stays active, no correction receipt, one refusal event;
--  (13) correct_not_page_row: a row whose key is not the page writer's: refused not_a_page_writer_row, unchanged;
--  (14) correct_identity: the read is out of scope but prints another course code: refused identity_not_proved, unchanged (QA HOLD 4);
--  (15) correct_campus: the row's own entry is in scope and a same-date entry for another campus is out of scope, in both orders: never
--       corrected, the row stays active, no correction receipt (QA HOLD 5);
--  (16) correct_newer_read: the older signed read holds the out-of-scope date, a newer signed read of the same bytes omits it: refused
--       no_entry_for_row, unchanged, nothing re-admitted (QA HOLD 3);
--  (17) correct_unknown_campus: an all-campus row whose newest read holds only an out-of-scope same-date entry naming a campus the university
--       does not have: refused no_entry_for_row, the row stays active, no correction receipt (QA HOLD #2464 23:17:50, s2135);
--  (18) correct_skipped_audit / (19) correct_nothing_new_audit: the row's only course_intake_dates row is an audit that wrote nothing (skipped,
--       nothing_new): it does not own the row, so the out-of-scope row is corrected (withdrawn, one reversible receipt) (release 121, s2135);
--  (20) correct_filled_owner: a filled date row owns it: refused use_intake_date_withdraw, unchanged (release 121);
--  (21) correct_locked: a manual intakes lock on the course: refused locked, unchanged (release 121).
--  (22) readback: the consumer read-back verdict with a second active row: ok only when both consumers answer and both show the date; a failed
--       Website or Zoho answer is never ok (QA HOLD 6); with no other row, an intakes value that is not a list ({} or absent) in either consumer
--       is never ok, and two empty lists are (QA HOLD #2464 23:17:50, s2135).
-- A missing prerequisite fails the test (s2127-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit

create or replace function pg_temp.s2127_scope(p_out jsonb, p_scope jsonb, p_date text, p_quote text) returns jsonb language sql as $f$
  -- every calendar-scoped entry gets this scope; the entry of p_date gets p_quote when given
  select jsonb_set(p_out, '{intakes}', coalesce((
    select jsonb_agg(case when jsonb_typeof(e->'calendar_scope') = 'object'
                          then jsonb_set(e, '{calendar_scope}', p_scope)
                               || case when p_quote is not null and e->>'date' = p_date then jsonb_build_object('quote', p_quote) else '{}'::jsonb end
                          else e end order by o)
      from jsonb_array_elements(p_out->'intakes') with ordinality q(e, o)), '[]'::jsonb))
$f$;

create or replace function pg_temp.s2127_map(p_provider uuid, p_version int, p_base jsonb, p_scope jsonb) returns void language sql as $f$
  -- the switched-on intakes version's calendar scope (null: none declared)
  update pipeline.uni_adapter_mapping_versions
     set mapping = case when p_scope is null then p_base #- '{calendar,scope}' else jsonb_set(p_base, '{calendar,scope}', p_scope) end
   where provider_id = p_provider and version = p_version
$f$;

create or replace function pg_temp.s2127_write(p_job uuid, p_course uuid) returns jsonb language plpgsql as $f$
  -- the governed writer for one course under its own intakes fence (as Admit now calls it)
declare f jsonb; r jsonb;
begin
  f := security.mdg_governed_begin_v1('s2127-test:' || p_course, array[p_course], array['intakes'], null);
  if not (coalesce(f->'claimed', '[]'::jsonb) ? p_course::text) then raise exception 's2127-setup: the test fence did not claim the course'; end if;
  r := security.reader_job_admit_intakes_v1(p_job, f || jsonb_build_object('scope_courses', jsonb_build_array(p_course)));
  perform security.mdg_governed_end_v1(f, 's2127_test');
  return r;
end $f$;

create or replace function pg_temp.s2127_answers(p_code text) returns boolean language plpgsql as $f$
  -- both consumers answer with the course item
declare w jsonb; z jsonb;
begin
  begin w := public.website_v3_course(p_code, 'IN'); exception when others then return false; end;
  begin z := public.zoho_v3_course(p_code); exception when others then return false; end;
  return jsonb_typeof(w->'item') = 'object' and not (w ? 'error') and jsonb_typeof(z->'item') = 'object' and not (z ? 'error');
end $f$;

do $t$
declare c uuid; p uuid; code text; ev uuid; rv text; jb uuid; o jsonb; ent jsonb; d date; y int; lc text; other text; cand record; vact int; base jsonb;
        r jsonb; k text; n int; rid uuid; res jsonb; got boolean; last text; cvact int; cbase jsonb; sc jsonb; se jsonb; sm jsonb; ocamp text;
        a_ent jsonb; b_ent jsonb; ord int; nj uuid; ids uuid[]; ids2 uuid[]; mon_quote text;
begin
  for cand in
    select z.* from (
      select distinct on (g.course_id) g.course_id, co.provider_id, co.course_code, x.evidence_id, x.reader_version, x.job_id, x.output, sl.code lc,
             exists (select 1 from pipeline.reader_job_items i where i.job_id = x.job_id and i.evidence_id = x.evidence_id and i.route = x.route
                       and i.result_reader_version = x.reader_version and i.fenced) signed
        from pipeline.coverage_course_pages g
        join pipeline.evidence_artifacts e on e.id = g.evidence_id
        join catalogue.courses co on co.id = g.course_id and co.lifecycle_status = 'active'
        join ref.study_levels sl on sl.id = co.study_level_id
        join pipeline.reader_job_results x on x.evidence_id = g.evidence_id and x.route = 'fields_v1' and x.status = 'ok' and x.evidence_sha256 = e.content_hash
       where g.status = 'bound' and x.recorded_at > now() - interval '21 days'  -- fixed: fixture search window
         and exists (select 1 from pipeline.mapping_module_state m where m.provider_id = co.provider_id and m.module = 'intakes' and m.active_version is not null)
         and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = co.id)
       order by g.course_id, x.recorded_at desc) z
     where z.signed and z.output->>'intake_status' = 'read' and upper(coalesce(z.output->>'cricos', '')) = upper(z.course_code)
       and z.output->'international_view' = 'true'::jsonb
       and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(z.output->'intakes') = 'array' then z.output->'intakes' else '[]'::jsonb end) e
                    where e->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and e->>'year' ~ '^\d{4}$' and e->>'kind' in ('month', 'session')
                      and jsonb_typeof(e->'calendar_scope') = 'object')
     limit 200  -- fixed: fixture sample size
  loop
    -- one calendar-dated entry, the only entry of the read with that date
    select e into ent from jsonb_array_elements(cand.output->'intakes') e
     where e->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and e->>'year' ~ '^\d{4}$' and e->>'kind' in ('month', 'session') and jsonb_typeof(e->'calendar_scope') = 'object'
       and (select count(*) from jsonb_array_elements(cand.output->'intakes') e2 where e2->>'date' = e->>'date') = 1
     limit 1;
    continue when ent is null;
    select s.active_version into cvact from pipeline.mapping_module_state s where s.provider_id = cand.provider_id and s.module = 'intakes';
    select v.mapping into cbase from pipeline.uni_adapter_mapping_versions v where v.provider_id = cand.provider_id and v.version = cvact;
    continue when jsonb_typeof(cbase->'calendar') is distinct from 'object';
    continue when not pg_temp.s2127_answers(cand.course_code);
    -- probe: with both scopes naming the course's level, the write admits the calendar date (typed proofs and every other writer check pass)
    got := false;
    begin
      update catalogue.course_intakes set status = 'inactive', source_intake_key = coalesce(source_intake_key, 'k') || ':s2127-aside'
       where course_id = cand.course_id and status = 'active';
      update pipeline.reader_job_results set output = pg_temp.s2127_scope(output, jsonb_build_object('levels', jsonb_build_array(cand.lc)), null, null)
       where evidence_id = cand.evidence_id and route = 'fields_v1' and reader_version = cand.reader_version;
      perform pg_temp.s2127_map(cand.provider_id, cvact, cbase, jsonb_build_object('levels', jsonb_build_array(cand.lc)));
      r := pg_temp.s2127_write(cand.job_id, cand.course_id); last := left(r::text, 500);
      got := exists (select 1 from catalogue.course_intakes i where i.course_id = cand.course_id and i.status = 'active' and i.start_date = (ent->>'date')::date);
      raise exception 's2127-probe';
    exception when raise_exception then if sqlerrm <> 's2127-probe' then raise; end if;
    end;
    continue when not got;
    c := cand.course_id; p := cand.provider_id; code := cand.course_code; ev := cand.evidence_id; rv := cand.reader_version; jb := cand.job_id;
    o := cand.output; lc := cand.lc; vact := cvact; base := cbase;
    exit;
  end loop;
  if c is null then raise exception 's2127-setup: no course whose signed, current, international read holds one calendar-dated entry the writer admits in scope and both consumers answer for (last probe: %)', last; end if;
  d := (ent->>'date')::date; y := (ent->>'year')::int; mon_quote := to_char(d, 'FMMonth') || ' ' || y::text;
  select s.code into other from ref.study_levels s where s.code <> lc and s.status = 'active' order by s.sort_order limit 1;
  if other is null then raise exception 's2127-setup: no other study level code'; end if;

  for k in select unnest(array['in_scope', 'no_scope', 'out_of_scope', 'unrecognised', 'scalar_levels', 'object_levels', 'stamp_mismatch',
                               'stamp_mismatch_month', 'month_only', 'gate', 'correct', 'correct_no_fault', 'correct_not_page_row', 'correct_identity',
                               'correct_campus', 'correct_newer_read', 'correct_unknown_campus', 'correct_skipped_audit', 'correct_nothing_new_audit',
                               'correct_filled_owner', 'correct_locked', 'readback']) loop
    begin
      update catalogue.course_intakes set status = 'inactive', source_intake_key = coalesce(source_intake_key, 'k') || ':s2127-aside'
       where course_id = c and status = 'active';
      if exists (select 1 from catalogue.course_intakes i where i.course_id = c and i.status = 'active') then raise exception 's2127-setup: the course still has an active row'; end if;

      if k in ('in_scope', 'no_scope', 'out_of_scope', 'unrecognised', 'scalar_levels', 'object_levels', 'stamp_mismatch', 'stamp_mismatch_month', 'month_only') then
        sc := case k when 'in_scope' then jsonb_build_object('levels', jsonb_build_array(lc))
                     when 'no_scope' then '{}'::jsonb
                     when 'unrecognised' then '{"levels": ["s2127 not a level code"]}'::jsonb
                     when 'scalar_levels' then jsonb_build_object('levels', lc)
                     when 'object_levels' then jsonb_build_object('levels', jsonb_build_object(lc, true))
                     else jsonb_build_object('levels', jsonb_build_array(other)) end;
        se := case when k like 'stamp_mismatch%' then '{}'::jsonb else sc end;           -- the scope stamped on the read's entries
        sm := case when k = 'no_scope' then null else sc end;                            -- the switched-on version's scope
        update pipeline.reader_job_results
           set output = pg_temp.s2127_scope(output, se, d::text, case when k in ('month_only', 'stamp_mismatch_month') then mon_quote end)
         where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
        perform pg_temp.s2127_map(p, vact, base, sm);
        r := pg_temp.s2127_write(jb, c);
        got := exists (select 1 from catalogue.course_intakes i where i.course_id = c and i.status = 'active' and i.start_date = d);
        if k in ('in_scope', 'no_scope') and not got then raise exception '(%) the in-scope calendar date was not written: %', k, left(r::text, 600); end if;
        if k not in ('in_scope', 'no_scope') and got then raise exception '(%) a calendar date outside the scope was written: %', k, left(r::text, 600); end if;
        if k not in ('in_scope', 'no_scope') and not exists (
             select 1 from jsonb_array_elements(r->'rows') x where x->>'course_id' = c::text
                and x->>'calendar_date_dropped' = (case when k in ('unrecognised', 'scalar_levels', 'object_levels') then 'calendar_scope_level_unrecognised'
                                                        else 'calendar_out_of_level_scope' end)) then
          raise exception '(%) the writer did not report the dropped calendar date: %', k, left(r::text, 600); end if;
        if k in ('month_only', 'stamp_mismatch_month') then
          select count(*) into n from catalogue.course_intakes i
           where i.course_id = c and i.status = 'active' and i.start_date is null and i.intake_year = y
             and i.source_intake_key like '%:page:month:' || y::text || '-' || to_char(d, 'MM') || ':%';
          if n <> 1 then raise exception '(%) % month-only rows for the printed month and year, not one: %', k, n, left(r::text, 600); end if;
          if exists (select 1 from catalogue.course_intakes i where i.course_id = c and i.status = 'active' and i.start_date is not null) then
            raise exception '(%) a dated row was written beside the month-only row', k; end if;
          select count(*) into n from pipeline.admin_control_events a join catalogue.course_intakes i on i.id::text = a.target
           where a.area = 'intakes' and a.action = 'month_only_insert' and i.course_id = c and i.status = 'active';
          if n <> 1 then raise exception '(%) % month_only_insert receipts, not one', k, n; end if;
        end if;

      elsif k = 'gate' then
        update pipeline.reader_job_results set output = pg_temp.s2127_scope(output, jsonb_build_object('levels', jsonb_build_array(lc)), null, null)
         where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
        perform pg_temp.s2127_map(p, vact, base, jsonb_build_object('levels', jsonb_build_array(lc)));
        perform pg_temp.s2127_write(jb, c);
        select i.id into rid from catalogue.course_intakes i where i.course_id = c and i.status = 'active' and i.start_date = d limit 1;
        if rid is null then raise exception 's2127-setup: (gate) no row to gate'; end if;
        perform pg_temp.s2127_map(p, vact, base, jsonb_build_object('levels', jsonb_build_array(other)));
        res := security.intake_fill_gate_v2(rid, array[ent->>'period'], null, null, false, '{}'::text[], y);
        if res->>'hold' is distinct from 'CALENDAR_OUT_OF_LEVEL_SCOPE' then raise exception '(gate) the gate did not hold the out-of-scope level: %', res; end if;
        perform pg_temp.s2127_map(p, vact, base, jsonb_build_object('levels', lc));
        res := security.intake_fill_gate_v2(rid, array[ent->>'period'], null, null, false, '{}'::text[], y);
        if res->>'hold' is distinct from 'CALENDAR_SCOPE_LEVEL_UNRECOGNISED' then raise exception '(gate) the gate did not hold a scalar levels value: %', res; end if;
        perform pg_temp.s2127_map(p, vact, base, jsonb_build_object('levels', jsonb_build_object(lc, true)));
        res := security.intake_fill_gate_v2(rid, array[ent->>'period'], null, null, false, '{}'::text[], y);
        if res->>'hold' is distinct from 'CALENDAR_SCOPE_LEVEL_UNRECOGNISED' then raise exception '(gate) the gate did not hold an object levels value: %', res; end if;
        perform pg_temp.s2127_map(p, vact, base, jsonb_build_object('levels', jsonb_build_array(lc)));
        res := security.intake_fill_gate_v2(rid, array[ent->>'period'], null, null, false, '{}'::text[], y);
        if res->>'hold' in ('CALENDAR_OUT_OF_LEVEL_SCOPE', 'CALENDAR_SCOPE_LEVEL_UNRECOGNISED') then raise exception '(gate) the gate held the course''s own level: %', res; end if;

      elsif k = 'readback' then
        -- QA HOLD 6: a second active row holds the date, so both consumers must answer and show it; a failed answer is never ok
        res := security.intake_correct_readback_v1(d, true, null, jsonb_build_object('item', jsonb_build_object('intakes', jsonb_build_array(jsonb_build_object('start_date', d)))));
        if (res->>'ok')::boolean then raise exception '(readback) ok with no Website answer: %', res; end if;
        res := security.intake_correct_readback_v1(d, true, jsonb_build_object('item', jsonb_build_object('intakes', jsonb_build_array(jsonb_build_object('start_date', d)))), null);
        if (res->>'ok')::boolean then raise exception '(readback) ok with no Zoho answer: %', res; end if;
        res := security.intake_correct_readback_v1(d, true, '{"error": {"code": "NOT_FOUND"}}'::jsonb, jsonb_build_object('item', jsonb_build_object('intakes', jsonb_build_array(jsonb_build_object('start_date', d)))));
        if (res->>'ok')::boolean then raise exception '(readback) ok with a Website error answer: %', res; end if;
        res := security.intake_correct_readback_v1(d, true, jsonb_build_object('item', jsonb_build_object('intakes', '[]'::jsonb)),
                                                    jsonb_build_object('item', jsonb_build_object('intakes', jsonb_build_array(jsonb_build_object('start_date', d)))));
        if (res->>'ok')::boolean then raise exception '(readback) ok while Website does not show a date another row holds: %', res; end if;
        res := security.intake_correct_readback_v1(d, true, jsonb_build_object('item', jsonb_build_object('intakes', jsonb_build_array(jsonb_build_object('start_date', d)))),
                                                    jsonb_build_object('item', jsonb_build_object('intakes', jsonb_build_array(jsonb_build_object('start_date', d)))));
        if not (res->>'ok')::boolean then raise exception '(readback) not ok with both consumers showing the held date: %', res; end if;
        res := security.intake_correct_readback_v1(d, false, jsonb_build_object('item', jsonb_build_object('intakes', jsonb_build_array(jsonb_build_object('start_date', d)))),
                                                    jsonb_build_object('item', jsonb_build_object('intakes', '[]'::jsonb)));
        if (res->>'ok')::boolean then raise exception '(readback) ok while Website still shows a withdrawn date: %', res; end if;
        -- s2135: a malformed intakes value is no answer, in either consumer; two empty lists are the positive control
        res := security.intake_correct_readback_v1(d, false, '{"item": {"intakes": {}}}'::jsonb, '{"item": {"intakes": []}}'::jsonb);
        if (res->>'ok')::boolean then raise exception '(readback) ok with a malformed Website intakes value: %', res; end if;
        res := security.intake_correct_readback_v1(d, false, '{"item": {"intakes": []}}'::jsonb, '{"item": {"intakes": {}}}'::jsonb);
        if (res->>'ok')::boolean then raise exception '(readback) ok with a malformed Zoho intakes value: %', res; end if;
        res := security.intake_correct_readback_v1(d, false, '{"item": {}}'::jsonb, '{"item": {"intakes": []}}'::jsonb);
        if (res->>'ok')::boolean then raise exception '(readback) ok with no Website intakes value: %', res; end if;
        res := security.intake_correct_readback_v1(d, false, '{"item": {"intakes": []}}'::jsonb, '{"item": {}}'::jsonb);
        if (res->>'ok')::boolean then raise exception '(readback) ok with no Zoho intakes value: %', res; end if;
        res := security.intake_correct_readback_v1(d, false, '{"item": {"intakes": []}}'::jsonb, '{"item": {"intakes": []}}'::jsonb);
        if not (res->>'ok')::boolean then raise exception '(readback) not ok with two empty lists and no other row: %', res; end if;

      else  -- the correction route: a row written with both scopes naming the course's level
        update pipeline.reader_job_results set output = pg_temp.s2127_scope(output, jsonb_build_object('levels', jsonb_build_array(lc)), null, null)
         where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
        perform pg_temp.s2127_map(p, vact, base, jsonb_build_object('levels', jsonb_build_array(lc)));
        perform pg_temp.s2127_write(jb, c);
        select i.id into rid from catalogue.course_intakes i where i.course_id = c and i.status = 'active' and i.start_date = d limit 1;
        if rid is null then raise exception 's2127-setup: (%) no row to correct', k; end if;
        ids := array(select i.id from catalogue.course_intakes i where i.course_id = c and i.status = 'active' order by i.id);
        if k in ('correct', 'correct_not_page_row', 'correct_identity', 'correct_newer_read', 'correct_unknown_campus', 'correct_skipped_audit',
                 'correct_nothing_new_audit', 'correct_filled_owner', 'correct_locked') then
          update pipeline.reader_job_results set output = pg_temp.s2127_scope(output, jsonb_build_object('levels', jsonb_build_array(other)), null, null)
           where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
        end if;
        if k = 'correct_not_page_row' then
          update catalogue.course_intakes set source_intake_key = 's2127:not-the-page-writer' where id = rid;
        elsif k = 'correct_identity' then
          update pipeline.reader_job_results set output = output || jsonb_build_object('cricos', 'X' || code, 'cricos_codes', jsonb_build_array('X' || code))
           where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
        elsif k in ('correct_skipped_audit', 'correct_nothing_new_audit', 'correct_filled_owner') then
          -- release 121: one course_intake_dates row names the intake, with the case's outcome
          insert into pipeline.course_intake_dates (intake_id, course_id, provider_id, outcome, rule, reason, applied_at, before_value, after_value)
          values (rid, c, p, case k when 'correct_skipped_audit' then 'skipped' when 'correct_nothing_new_audit' then 'nothing_new' else 'filled' end,
                  's2127-test', 's2127 rolled-back test', now(), '{}'::jsonb, '{}'::jsonb);
          if (select count(*) from pipeline.course_intake_dates where intake_id = rid) <> 1 then
            raise exception 's2127-setup: (%) the intake does not have exactly the planted date row', k; end if;
        elsif k = 'correct_locked' then
          insert into pipeline.manual_locks (entity, entity_id, field, mode, set_at) values ('course', c, 'intakes', 'value', now());
        elsif k = 'correct_unknown_campus' then
          -- s2135: an all-campus row; the read's only entry of that date (out of scope) names a campus no active campus of the university has
          update catalogue.course_intakes set campus_id = null where id = rid;
          if exists (select 1 from catalogue.campuses cp where cp.provider_id = p and cp.status = 'active' and lower(cp.name) = 's2127 campus the university does not have') then
            raise exception 's2127-setup: (correct_unknown_campus) the planted campus name exists'; end if;
          update pipeline.reader_job_results
             set output = jsonb_set(output, '{intakes}', coalesce((select jsonb_agg(case when e->>'date' = d::text then e || jsonb_build_object('campus', 's2127 campus the university does not have') else e end)
                                                                  from jsonb_array_elements(output->'intakes') e), '[]'::jsonb))
           where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
          if (select count(*) from jsonb_array_elements((select output->'intakes' from pipeline.reader_job_results where evidence_id = ev and route = 'fields_v1' and reader_version = rv)) e
               where e->>'date' = d::text) <> 1 then raise exception 's2127-setup: (correct_unknown_campus) not exactly one entry of the date'; end if;
        elsif k = 'correct_newer_read' then
          -- a newer signed read of the same stored bytes (its own job, fenced) that no longer holds the date
          nj := gen_random_uuid();
          insert into pipeline.reader_jobs
          select (jsonb_populate_record(null::pipeline.reader_jobs, to_jsonb(j) || jsonb_build_object('id', nj))).* from pipeline.reader_jobs j where j.id = jb;
          insert into pipeline.reader_job_items
          select (jsonb_populate_record(null::pipeline.reader_job_items, to_jsonb(it) || jsonb_build_object('job_id', nj, 'result_reader_version', rv || '-s2127b', 'fenced', true))).*
            from pipeline.reader_job_items it where it.job_id = jb and it.evidence_id = ev;
          insert into pipeline.reader_job_results
          select (jsonb_populate_record(null::pipeline.reader_job_results, to_jsonb(x) || jsonb_build_object(
                    'job_id', nj, 'reader_version', rv || '-s2127b', 'recorded_at', greatest(x.recorded_at, now()) + interval '1 second',
                    'output', jsonb_set(x.output, '{intakes}', coalesce((select jsonb_agg(e) from jsonb_array_elements(x.output->'intakes') e where e->>'date' is distinct from d::text), '[]'::jsonb))))).*
            from pipeline.reader_job_results x where x.evidence_id = ev and x.route = 'fields_v1' and x.reader_version = rv;
        end if;

        if k = 'correct_campus' then
          -- the row's own entry (in scope) and a same-date entry for another campus (out of scope), in both orders
          select cp.name into ocamp from catalogue.campuses cp join catalogue.course_intakes i on i.id = rid
           where cp.provider_id = p and cp.status = 'active' and cp.id is distinct from i.campus_id order by cp.name limit 1;
          select e into a_ent from jsonb_array_elements((select output->'intakes' from pipeline.reader_job_results where evidence_id = ev and route = 'fields_v1' and reader_version = rv)) e
           where e->>'date' = d::text limit 1;
          b_ent := a_ent || jsonb_build_object('campus', coalesce(ocamp, 's2127 another campus'), 'calendar_scope', jsonb_build_object('levels', jsonb_build_array(other)));
          for ord in 1 .. 2 loop
            update pipeline.reader_job_results
               set output = jsonb_set(output, '{intakes}',
                              coalesce((select jsonb_agg(e) from jsonb_array_elements(output->'intakes') e where e->>'date' is distinct from d::text), '[]'::jsonb)
                              || case when ord = 1 then jsonb_build_array(b_ent, a_ent) else jsonb_build_array(a_ent, b_ent) end)
             where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
            res := security.intake_row_correct_v1(rid, 's2127 test', 's2127');
            if coalesce((res->>'corrected')::boolean, false) or res->>'refused' not in ('no_fault_proved', 'ambiguous_entry') then
              raise exception '(correct_campus, order %) another campus''s entry decided the row: %', ord, res; end if;
            if (select status from catalogue.course_intakes where id = rid) <> 'active' then raise exception '(correct_campus, order %) the row was changed', ord; end if;
          end loop;
          if exists (select 1 from pipeline.admin_control_events a where a.action = 'intake_row_correct' and a.target = rid::text) then
            raise exception '(correct_campus) a refused call wrote a correction receipt'; end if;
          select count(*) into n from pipeline.admin_control_events a where a.action = 'intake_row_correct_refused' and a.target = rid::text;
          if n <> 2 then raise exception '(correct_campus) % refusal events, not two', n; end if;
        else
          res := security.intake_row_correct_v1(rid, 's2127 test', 's2127');
          if k = 'correct' then
            if not coalesce((res->>'corrected')::boolean, false) then raise exception '(correct) the correction was refused: %', res; end if;
            if (select status from catalogue.course_intakes where id = rid) <> 'withdrawn' then raise exception '(correct) the row was not withdrawn'; end if;
            if exists (select 1 from catalogue.course_intakes i where i.course_id = c and i.status = 'active' and i.start_date = d) then
              raise exception '(correct) a row with the calendar date is still active: %', left(res::text, 600); end if;
            select count(*) into n from pipeline.admin_control_events a
             where a.area = 'intakes' and a.action = 'intake_row_correct' and a.target = rid::text
               and a.detail->'before'->>'start_date' = d::text and a.detail->'reverse'->>'reactivate' = rid::text and (a.detail->>'reversible')::boolean;
            if n <> 1 then raise exception '(correct) % reversible correction receipts keeping the previous row, not one', n; end if;
            if res->>'fault' <> 'calendar_out_of_level_scope' then raise exception '(correct) the result does not carry the fault: %', res; end if;
            -- QA HOLD 7: the read-back is real: both consumers answered and neither shows the withdrawn date
            if res->'consumers'->>'publisher' is distinct from 'refreshed' then
              raise exception 's2127-setup: (correct) the publisher did not refresh in this run (%); the read-back cannot be proved, run again', res->'publish'; end if;
            if not coalesce((res->'consumers'->>'ok')::boolean, false) or (res->'consumers'->>'website_shows_date')::boolean
               or (res->'consumers'->>'zoho_shows_date')::boolean or not (res->'consumers'->>'website_answered')::boolean
               or not (res->'consumers'->>'zoho_answered')::boolean then
              raise exception '(correct) the consumers do not read back the correction: %', res->'consumers'; end if;
            res := security.intake_row_correct_v1(rid, 's2127 test', 's2127');
            if res->>'refused' is distinct from 'not_active' then raise exception '(correct) a second call was not refused not_active: %', res; end if;
          elsif k in ('correct_skipped_audit', 'correct_nothing_new_audit') then
            -- release 121: an audit row does not own the row; the signed-read correction runs
            if not coalesce((res->>'corrected')::boolean, false) then raise exception '(%) an audit date row stopped the correction: %', k, res; end if;
            if (select status from catalogue.course_intakes where id = rid) <> 'withdrawn' then raise exception '(%) the row was not withdrawn', k; end if;
            select count(*) into n from pipeline.admin_control_events a
             where a.area = 'intakes' and a.action = 'intake_row_correct' and a.target = rid::text and (a.detail->>'reversible')::boolean;
            if n <> 1 then raise exception '(%) % reversible correction receipts, not one', k, n; end if;
          else
            if res->>'refused' is distinct from (case k when 'correct_no_fault' then 'no_fault_proved' when 'correct_not_page_row' then 'not_a_page_writer_row'
                                                         when 'correct_identity' then 'identity_not_proved' when 'correct_filled_owner' then 'use_intake_date_withdraw'
                                                         when 'correct_locked' then 'locked' else 'no_entry_for_row' end) then
              raise exception '(%) not refused as expected: %', k, res; end if;
            if (select status from catalogue.course_intakes where id = rid) <> 'active' then raise exception '(%) a refused call changed the row', k; end if;
            if exists (select 1 from pipeline.admin_control_events a where a.action = 'intake_row_correct' and a.target = rid::text) then
              raise exception '(%) a refused call wrote a correction receipt', k; end if;
            select count(*) into n from pipeline.admin_control_events a where a.action = 'intake_row_correct_refused' and a.target = rid::text;
            if n <> 1 then raise exception '(%) % refusal events, not one', k, n; end if;
            ids2 := array(select i.id from catalogue.course_intakes i where i.course_id = c and i.status = 'active' order by i.id);
            if ids2 is distinct from ids then raise exception '(%) a refused call re-admitted or withdrew rows: % -> %', k, ids, ids2; end if;
          end if;
        end if;
      end if;
      raise exception 's2127-undo';
    exception when raise_exception then if sqlerrm <> 's2127-undo' then raise; end if;
    end;
  end loop;

  raise exception 'CF-DBTEST-PASSED s2127 (course %, job %, 22 cases)', c, jb;
end $t$;
