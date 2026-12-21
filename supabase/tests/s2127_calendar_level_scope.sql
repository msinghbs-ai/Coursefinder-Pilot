-- CF-247 s2127 (COORD-S1 release 115 item 1(a) and 1(b)), rolled back. A course whose bound page's newest signed, current, international fields_v1
-- result holds an intake entry dated from the official calendar (kind month or session, with the calendar scope its configuration declares) and whose
-- in-scope write admits that date (probed first; none named, taken from the live store). Each case starts from the course with no active intake row
-- (its rows set inactive, their keys moved aside) and is undone:
--   (1) in_scope: the entry's scope names the course's own study level code: the dated row is written (control);
--   (2) no_scope: no levels declared: the dated row is written (unchanged behaviour);
--   (3) out_of_scope: the scope names another level code: no row with that date; the writer reports calendar_date_dropped calendar_out_of_level_scope;
--   (4) unrecognised: the scope names a word that is no study level code: no dated row; calendar_scope_level_unrecognised;
--   (5) month_only: out of scope, the entry's quote prints "<Month> <year>": a month-only row (that year and month in its key, no start date), one
--       month_only_insert receipt, no row with the calendar date;
--   (6) gate: the calendar fill gate holds CALENDAR_OUT_OF_LEVEL_SCOPE when the switched-on intakes scope names another level, and not for the
--       course's own level;
--   (7) correct: a row written in scope, then its read's scope turned out of scope: security.intake_row_correct_v1 withdraws it with one
--       reversible intake_row_correct receipt keeping the previous row, re-admits nothing dated, publishes; a second call is refused not_active;
--   (8) correct_no_fault: the row's read is in scope: refused no_fault_proved, the row stays active, no correction receipt, one refusal event;
--   (9) correct_not_page_row: a row whose key is not the page writer's: refused not_a_page_writer_row, unchanged.
-- A missing prerequisite fails the test (s2127-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit

create or replace function pg_temp.s2127_levels(p_out jsonb, p_levels jsonb, p_date text, p_quote text) returns jsonb language sql as $f$
  -- every calendar-scoped entry gets these levels (null: no levels); the entry of p_date gets p_quote when given
  select jsonb_set(p_out, '{intakes}', coalesce((
    select jsonb_agg(case when jsonb_typeof(e->'calendar_scope') = 'object'
                          then (case when p_levels is null then e #- '{calendar_scope,levels}' else jsonb_set(e, '{calendar_scope,levels}', p_levels) end)
                               || case when p_quote is not null and e->>'date' = p_date then jsonb_build_object('quote', p_quote) else '{}'::jsonb end
                          else e end order by o)
      from jsonb_array_elements(p_out->'intakes') with ordinality q(e, o)), '[]'::jsonb))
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

do $t$
declare c uuid; p uuid; code text; ev uuid; rv text; jb uuid; o jsonb; ent jsonb; d date; y int; lc text; other text; cand record; vact int; base jsonb;
        r jsonb; k text; n int; rid uuid; res jsonb; got boolean; last text;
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
    -- probe: the in-scope write admits the calendar date for this course (typed proofs and every other writer check pass)
    select e into ent from jsonb_array_elements(cand.output->'intakes') e
     where e->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and e->>'year' ~ '^\d{4}$' and e->>'kind' in ('month', 'session') and jsonb_typeof(e->'calendar_scope') = 'object' limit 1;
    got := false;
    begin
      update catalogue.course_intakes set status = 'inactive', source_intake_key = coalesce(source_intake_key, 'k') || ':s2127-aside'
       where course_id = cand.course_id and status = 'active';
      update pipeline.reader_job_results set output = pg_temp.s2127_levels(output, jsonb_build_array(cand.lc), null, null)
       where evidence_id = cand.evidence_id and route = 'fields_v1' and reader_version = cand.reader_version;
      r := pg_temp.s2127_write(cand.job_id, cand.course_id); last := left(r::text, 500);
      got := exists (select 1 from catalogue.course_intakes i where i.course_id = cand.course_id and i.status = 'active' and i.start_date = (ent->>'date')::date);
      raise exception 's2127-probe';
    exception when raise_exception then if sqlerrm <> 's2127-probe' then raise; end if;
    end;
    continue when not got;
    c := cand.course_id; p := cand.provider_id; code := cand.course_code; ev := cand.evidence_id; rv := cand.reader_version; jb := cand.job_id;
    o := cand.output; lc := cand.lc;
    exit;
  end loop;
  if c is null then raise exception 's2127-setup: no course whose signed, current, international read holds a calendar-dated entry the writer admits in scope (last probe: %)', last; end if;
  d := (ent->>'date')::date; y := (ent->>'year')::int;
  select s.code into other from ref.study_levels s where s.code <> lc and s.status = 'active' order by s.sort_order limit 1;
  if other is null then raise exception 's2127-setup: no other study level code'; end if;
  select s.active_version into vact from pipeline.mapping_module_state s where s.provider_id = p and s.module = 'intakes';
  select v.mapping into base from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version = vact;
  if base is null then raise exception 's2127-setup: no switched-on intakes mapping'; end if;

  for k in select unnest(array['in_scope', 'no_scope', 'out_of_scope', 'unrecognised', 'month_only', 'gate', 'correct', 'correct_no_fault', 'correct_not_page_row']) loop
    begin
      update catalogue.course_intakes set status = 'inactive', source_intake_key = coalesce(source_intake_key, 'k') || ':s2127-aside'
       where course_id = c and status = 'active';
      if exists (select 1 from catalogue.course_intakes i where i.course_id = c and i.status = 'active') then raise exception 's2127-setup: the course still has an active row'; end if;

      if k in ('in_scope', 'no_scope', 'out_of_scope', 'unrecognised', 'month_only') then
        update pipeline.reader_job_results
           set output = pg_temp.s2127_levels(output,
                          case k when 'in_scope' then jsonb_build_array(lc) when 'no_scope' then null when 'unrecognised' then '["s2127 not a level code"]'::jsonb
                                 else jsonb_build_array(other) end, d::text,
                          case when k = 'month_only' then to_char(d, 'FMMonth') || ' ' || y::text end)
         where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
        r := pg_temp.s2127_write(jb, c);
        got := exists (select 1 from catalogue.course_intakes i where i.course_id = c and i.status = 'active' and i.start_date = d);
        if k in ('in_scope', 'no_scope') and not got then raise exception '(%) the in-scope calendar date was not written: %', k, left(r::text, 600); end if;
        if k in ('out_of_scope', 'unrecognised', 'month_only') and got then raise exception '(%) a calendar date outside the scope was written: %', k, left(r::text, 600); end if;
        if k in ('out_of_scope', 'unrecognised', 'month_only') and not exists (
             select 1 from jsonb_array_elements(r->'rows') x where x->>'course_id' = c::text
                and x->>'calendar_date_dropped' = (case k when 'unrecognised' then 'calendar_scope_level_unrecognised' else 'calendar_out_of_level_scope' end)) then
          raise exception '(%) the writer did not report the dropped calendar date: %', k, left(r::text, 600); end if;
        if k = 'month_only' then
          select count(*) into n from catalogue.course_intakes i
           where i.course_id = c and i.status = 'active' and i.start_date is null and i.intake_year = y
             and i.source_intake_key like '%:page:month:' || y::text || '-' || to_char(d, 'MM') || ':%';
          if n <> 1 then raise exception '(5) % month-only rows for the printed month and year, not one: %', n, left(r::text, 600); end if;
          select count(*) into n from pipeline.admin_control_events a join catalogue.course_intakes i on i.id::text = a.target
           where a.area = 'intakes' and a.action = 'month_only_insert' and i.course_id = c and i.status = 'active';
          if n <> 1 then raise exception '(5) % month_only_insert receipts, not one', n; end if;
        end if;

      elsif k = 'gate' then
        update pipeline.reader_job_results set output = pg_temp.s2127_levels(output, jsonb_build_array(lc), null, null)
         where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
        perform pg_temp.s2127_write(jb, c);
        select i.id into rid from catalogue.course_intakes i where i.course_id = c and i.status = 'active' and i.start_date = d limit 1;
        if rid is null then raise exception 's2127-setup: (6) no row to gate'; end if;
        update pipeline.uni_adapter_mapping_versions set mapping = jsonb_set(base, '{calendar,scope}', jsonb_build_object('levels', jsonb_build_array(other)))
         where provider_id = p and version = vact;
        res := security.intake_fill_gate_v2(rid, array[ent->>'period'], null, null, false, '{}'::text[], y);
        if res->>'hold' is distinct from 'CALENDAR_OUT_OF_LEVEL_SCOPE' then raise exception '(6) the gate did not hold the out-of-scope level: %', res; end if;
        update pipeline.uni_adapter_mapping_versions set mapping = jsonb_set(base, '{calendar,scope}', jsonb_build_object('levels', jsonb_build_array(lc)))
         where provider_id = p and version = vact;
        res := security.intake_fill_gate_v2(rid, array[ent->>'period'], null, null, false, '{}'::text[], y);
        if res->>'hold' in ('CALENDAR_OUT_OF_LEVEL_SCOPE', 'CALENDAR_SCOPE_LEVEL_UNRECOGNISED') then raise exception '(6) the gate held the course''s own level: %', res; end if;

      else  -- the correction route
        update pipeline.reader_job_results set output = pg_temp.s2127_levels(output, jsonb_build_array(lc), null, null)
         where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
        perform pg_temp.s2127_write(jb, c);
        select i.id into rid from catalogue.course_intakes i where i.course_id = c and i.status = 'active' and i.start_date = d limit 1;
        if rid is null then raise exception 's2127-setup: (%) no row to correct', k; end if;
        if k = 'correct' then
          update pipeline.reader_job_results set output = pg_temp.s2127_levels(output, jsonb_build_array(other), null, null)
           where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
        elsif k = 'correct_not_page_row' then
          update catalogue.course_intakes set source_intake_key = 's2127:not-the-page-writer' where id = rid;
          update pipeline.reader_job_results set output = pg_temp.s2127_levels(output, jsonb_build_array(other), null, null)
           where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
        end if;
        res := security.intake_row_correct_v1(rid, 's2127 test', 's2127');
        if k = 'correct' then
          if not coalesce((res->>'corrected')::boolean, false) then raise exception '(7) the correction was refused: %', res; end if;
          if (select status from catalogue.course_intakes where id = rid) <> 'withdrawn' then raise exception '(7) the row was not withdrawn'; end if;
          if exists (select 1 from catalogue.course_intakes i where i.course_id = c and i.status = 'active' and i.start_date = d) then
            raise exception '(7) a row with the calendar date is still active: %', left(res::text, 600); end if;
          select count(*) into n from pipeline.admin_control_events a
           where a.area = 'intakes' and a.action = 'intake_row_correct' and a.target = rid::text
             and a.detail->'before'->>'start_date' = d::text and a.detail->'reverse'->>'reactivate' = rid::text and (a.detail->>'reversible')::boolean;
          if n <> 1 then raise exception '(7) % reversible correction receipts keeping the previous row, not one', n; end if;
          if res->>'fault' <> 'calendar_out_of_level_scope' or not (res ? 'consumers') then raise exception '(7) the result does not carry the fault and read-back: %', res; end if;
          res := security.intake_row_correct_v1(rid, 's2127 test', 's2127');
          if res->>'refused' is distinct from 'not_active' then raise exception '(7) a second call was not refused not_active: %', res; end if;
        else
          if res->>'refused' is distinct from (case k when 'correct_no_fault' then 'no_fault_proved' else 'not_a_page_writer_row' end) then
            raise exception '(%) not refused as expected: %', k, res; end if;
          if (select status from catalogue.course_intakes where id = rid) <> 'active' then raise exception '(%) a refused call changed the row', k; end if;
          if exists (select 1 from pipeline.admin_control_events a where a.action = 'intake_row_correct' and a.target = rid::text) then
            raise exception '(%) a refused call wrote a correction receipt', k; end if;
          select count(*) into n from pipeline.admin_control_events a where a.action = 'intake_row_correct_refused' and a.target = rid::text;
          if n <> 1 then raise exception '(%) % refusal events, not one', k, n; end if;
        end if;
      end if;
      raise exception 's2127-undo';
    exception when raise_exception then if sqlerrm <> 's2127-undo' then raise; end if;
    end;
  end loop;

  raise exception 'CF-DBTEST-PASSED s2127 (course %, job %, 9 cases)', c, jb;
end $t$;
