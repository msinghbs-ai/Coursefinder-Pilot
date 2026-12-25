-- CF-247 s2189 Untether-Core (COORD-S1 releases 212 §2 case 4, 215 §4, 216 §3, 217 §2 (b), 220 §3). Untether-Core is a §6 name of
-- V743-UNTETHER-PROGRAMME (UNTETHER-01 §5 to §8), approved by name by the Platform Admin. One change in five generic parts (no university value):
-- (i) a fee schedule heading that prints an issue date beside the fee year ("<fee year> ... Fees | <month> <other year>") proved no window and
--     returned OTHER_YEAR, and no rule key could say that a printed phrase is not a fee year.
--   * New generic reader rule key fees.schedule_not_fee_year_patterns (regular expression list, optional), registered here with no value. The C1
--     operation fee_schedule_block (op-fee-schedule-block.ts) takes each phrase it matches out of a line before reading the line's years, in
--     provenWindows (the heading and the document's audience line), boundary (OTHER_YEAR) and the row check (ROW_CONTRADICTS_HEADING) only.
--     With no value set, every year counts as before, so nothing reads differently when this is applied.
--   * A year after a month name is not skipped in general: a heading such as "commencing <month> <year>" names another cohort and still bounds. Only
--     the phrases a university's own value names are taken out; COORD-S1 sets each value as a provider rule row (Rule 0 §2).
-- (ii), (iii) and (v) are in the C1 operation only (op-fee-schedule-block.ts; no database object): a table's own title directly above its header
--     block is no TABLE_END for its rows (with no proven block the walk still stops there, NO_PROVEN_HEADING; a later table's title still ends the
--     table); a column header printed one cell per line between a title and the first data row is read as one block for the heading proof, and a
--     header wrapped over several rows of the same cell count is joined cell by cell for the amount column; a year printed inside a data row (a
--     course code, an amount marker or an amount cell) bounds only that row. They take effect with the next reader image (HOLD c32e03af1086 kept).
-- (iv) here: the Admit now intake writer (security.reader_job_admit_intakes_v1) holds a dated start whose read does not prove the international
--     view (dated_audience_not_proved), as its month-only rule (s2126) and D74 already do (release 213 §2: the gap answered 25 Dec 23:45). Nothing
--     already live is withdrawn or moved; only later writes are held.
-- Renamed from 20261217225000 to 20261217227000 (release 220 §3): #2571 put 20261217226000 live first.
-- Live definition replaced (read 26 Dec 2026 03:5x AEDT, live head 20261217226000; the migration stops if it differs):
--     security.reader_job_admit_intakes_v1(uuid, jsonb)    definition md5 3825a88b269ec5f5242b780e182cdd2b
-- No catalogue value: no university, word, month, pattern or year. G3 untouched. Nothing dropped or deleted. No job, no table, no setting.
-- No temporary objects. Spend: none.
-- Replaces: security.reader_job_admit_intakes_v1(uuid, jsonb), in place; nothing else (new key beside the existing fee schedule keys)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2189-fee-not-fee-year-key-contract.spec.mjs; tests/uat/cf-247-s2189-untether-core-header-block-contract.spec.mjs;
--   rolled-back database test supabase/tests/s2189_fee_not_fee_year_key.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure)) <> '3825a88b269ec5f5242b780e182cdd2b' then
    raise exception 's2189 pre-flight: security.reader_job_admit_intakes_v1 differs from the definition read'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('fees', 'schedule_not_fee_year_patterns', 'Fee schedule: printed phrase that is not a fee year',
        'Patterns for a printed phrase whose year is not a fee year, for example the date a fee list was issued. The phrase is taken out of a heading, a boundary line or a row before its years are read, so it neither proves nor stops a table. Set it only for the exact phrase the university prints; a cohort phrase such as "commencing" a month and year still bounds a table.',
        'regex_list', null, 0, 'patterns', 'reader container op fee_schedule_block (C1), s2189', true, 636, 'CF-247 s2189 Untether-Core (COORD-S1 release 212 §2 case 4)')
on conflict do nothing;

-- (iv) security.reader_job_admit_intakes_v1(uuid, jsonb)
CREATE OR REPLACE FUNCTION security.reader_job_admit_intakes_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- the trusted caller's step after a fields job: each dated intake read on the course's own page (bound, its own CRICOS code) of a university whose
-- intakes module is active is admitted once; a date already live is unchanged; Rule B: a month-only reading takes its calendar date only when
-- that date falls in the month the page states (a day is never inferred from a month alone)
declare j pipeline.reader_jobs%rowtype; r record; v_id uuid; v_campus uuid; v_res jsonb; v_out jsonb := '[]'::jsonb; v_n jsonb := '{}'::jsonb; k text; v_courses uuid[] := '{}'; v_mon int;  -- CF-247 s2123
        v_cs text;  -- CF-247 s2127
        v_sample int := security.pipeline_num_v1('gdam.readback_consumer_sample', 50)::int; v_pub jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in
    select g.course_id, c.provider_id, c.course_code, res.evidence_id, x.v, case when pg_input_is_valid(x.v->>'date', 'date') then (x.v->>'date')::date end d,
           case when pg_input_is_valid(x.v->>'year', 'integer') then (x.v->>'year')::int end y,
           -- CF-247 s2183 T10: a start whose date or year is no date or number is held (malformed_reading), never corrected; the others go on
           (x.v->>'date' is not null and not pg_input_is_valid(x.v->>'date', 'date')) or (x.v->>'year' is not null and not pg_input_is_valid(x.v->>'year', 'integer')) malformed,
           nullif(btrim(x.v->>'campus'), '') campus, nullif(btrim(coalesce(x.v->>'period', '')), '') period, x.v->>'kind' kind, x.v->>'quote' quote,
           res.output->'intakes' facts, res.output->'international_view' iv,  -- CF-247 s2126
           x.v->'calendar_scope' cscope,  -- CF-247 s2127
           security.d74_job_mapping_active_v1(c.provider_id, p_job, 'intakes') active  -- CF-247 s2182 T09: read with the start dates version that is active
      from pipeline.reader_job_item_results res
      -- CF-247 s2161 (release 142): the course's bound page, or the bound page whose switched-on intakes view this signed copy is
      join lateral (select g0.course_id, g0.url from pipeline.coverage_course_pages g0 where g0.evidence_id = res.evidence_id and g0.status = 'bound'
                    union all
                    select g1.course_id, g1.url
                      from (select security.intake_view_bound_course_v1(res.job_id, res.evidence_id, res.output) cid) vw
                      join pipeline.coverage_course_pages g1 on g1.course_id = vw.cid and g1.status = 'bound') g on true
      join catalogue.courses c on c.id = g.course_id
      cross join lateral jsonb_array_elements(case when jsonb_typeof(res.output->'intakes') = 'array' then res.output->'intakes' else '[]'::jsonb end) with ordinality x(v, ord)
     where res.job_id = p_job and res.status = 'ok' and res.output->>'intake_status' = 'read' and security.intake_read_names_course_v1(g.course_id, c.course_code, res.output, g.url)  -- CF-247 s2156 (release 137)
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope
       and security.typed_allows_v1(p_job, res.evidence_id, g.course_id, c.provider_id, 'intakes', x.ord::int, x.v->>'date')  -- CF-247 s1966 part 2
  loop
    v_res := null; v_id := null; v_campus := null;
    -- CF-247 s2123 (release 111 §1(b)): the one calendar month the entry's own period names, if it names exactly one
    v_mon := (select min(m) from generate_series(1, 12) m
               where lower(coalesce(r.period, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1);
    -- CF-247 s2127 (release 115 item 1(a)): a calendar date (a month or session entry dated from the official calendar, carrying the scope its
    -- configuration declares) stands only for a course whose study level that scope names; otherwise the date is dropped before any write and the
    -- entry is a month-only entry (its month from its own quote when the period names none) under the month-only proofs, or held by the reason.
    -- The stamped scope and the switched-on scope must both prove the level, the same rule as the fill gate (QA HOLD #2464 21:20)
    v_cs := case when r.d is not null
                 then security.intake_calendar_date_fault_v1(r.course_id, r.provider_id,
                        jsonb_build_object('date', r.d, 'kind', r.kind, 'calendar_scope', r.cscope)) end;
    if v_cs is not null then
      r.d := null;
      v_mon := coalesce(v_mon, (select min(m) from generate_series(1, 12) m
                                 where lower(coalesce(r.quote, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1));
    end if;
    if not r.active then v_res := jsonb_build_object('outcome', 'held', 'reason', 'module_not_active');
    elsif r.malformed then v_res := jsonb_build_object('outcome', 'held', 'reason', 'malformed_reading');
    -- s2185 T14: a named campus that cannot be placed is held, never written for the whole course; a date withdrawn from this very copy is held
    elsif r.campus is not null and security.intake_named_campus_v1(r.provider_id, r.campus) is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'campus_unproved');
    elsif r.d is not null and exists (select 1 from catalogue.course_intakes w where w.course_id = r.course_id and w.status = 'withdrawn' and w.start_date = r.d and w.evidence_id = r.evidence_id) then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'withdrawn_from_this_copy');  -- CF-247 s2183 T10
    -- CF-247 s2189 (Untether-Core, releases 215 §4 (iv) and 213 §2): a dated start stands on the read's international view (JSON true), as the month-only
    -- rule below and D74 (DOMESTIC_VIEW_SELECTED, INTERNATIONAL_VIEW_UNPROVED) already require; a domestic or unproved view is held, never written
    elsif r.d is not null and r.iv is distinct from 'true'::jsonb then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'dated_audience_not_proved');
    elsif v_cs is not null and (r.y is null or v_mon is null) then v_res := jsonb_build_object('outcome', 'held', 'reason', v_cs);
    -- CF-247 s2126 (QA HOLDs #2461 18:27; release 97 §1): a month-only row stands on the read's international view (JSON true) and on the entry's own signed quote or period printing the month followed by exactly the target year, no other year
    elsif r.d is null and r.y is not null and v_mon is not null
          and r.iv is distinct from 'true'::jsonb then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_audience_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null
          and (not (coalesce(r.quote, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M')
                    or coalesce(r.period, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M'))
               or security.intake_commencement_year_proof_v1(r.facts, r.quote, array[r.period], r.y) ? 'hold') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_year_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null then
      -- CF-247 s2123 (release 111 §1(b), 113 §2): a month-only entry is a month-only row, the month and year as printed, no day (Rule B: a day is
      -- never inferred from a month); an active row of the same year and month (dated in it, or undated and labelled with it) is unchanged
      if r.campus is not null then
        v_campus := security.intake_named_campus_v1(r.provider_id, r.campus);  -- s2185 T14: the campus is found as D74 finds it
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.intake_year = r.y
         and (extract(month from x.start_date) = v_mon
              or (x.start_date is null and lower(coalesce(x.intake_label, '')) ~ ('\m' || lower(to_char(make_date(2000, v_mon, 1), 'FMMonth')) || '\M')))
         and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(make_date(r.y, v_mon, 1), 'FMMonth YYYY')), null, v_campus, 'active', security.coverage_sweep_source(r.provider_id),
                  r.evidence_id, 0.9, lower(r.course_code) || ':page:month:' || r.y::text || '-' || lpad(v_mon::text, 2, '0') || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'month_only', 'intake_id', v_id, 'month', v_mon, 'year', r.y); v_courses := v_courses || r.course_id;
            -- CF-247 s2126 (QA HOLD #2461 18:27): one reversible receipt for the row on the shared insert path, whichever caller ran the writer
            insert into pipeline.admin_control_events (area, action, target, detail)
            values ('intakes', 'month_only_insert', v_id::text,
                    jsonb_build_object('contract', 'pilot_write_v1', 'table', 'catalogue.course_intakes', 'field', 'intakes', 'write', 'insert', 'row_id', v_id,
                                       'course_id', r.course_id, 'provider_id', r.provider_id, 'job', p_job, 'evidence_id', r.evidence_id, 'month', v_mon, 'year', r.y,
                                       'period', r.period, 'quote', left(r.quote, 300), 'start_date', null, 'reversible', true,
                                       'reverse', jsonb_build_object('deactivate', v_id),
                                       'decision', 'COORD-S1 releases 111 §1(b) and 113 §2: a month-only entry is a month-only row, no day'));
          end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    elsif r.d is null or r.y is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'no_date');
    elsif r.kind = 'month' and lower(coalesce(r.quote, '')) !~ ('\m' || lower(to_char(r.d, 'FMMonth')) || '\M|\m' || lower(to_char(r.d, 'Mon')) || '\M') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'rule_b_month_differs');
    else
      if r.campus is not null then
        v_campus := security.intake_named_campus_v1(r.provider_id, r.campus);  -- s2185 T14: the campus is found as D74 finds it
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.start_date = r.d and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(r.d, 'FMMonth')), r.d, v_campus, 'active', security.coverage_sweep_source(r.provider_id), r.evidence_id, 0.9,
                  lower(r.course_code) || ':page:' || r.d::text || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'admitted', 'intake_id', v_id,
    'first_cycle_after',jsonb_build_object('course_id',r.course_id,'intake_year',r.y,
      'intake_label',coalesce(r.period,to_char(r.d,'FMMonth')),'start_date',r.d,'campus_id',v_campus,
      'status','active','source_id',security.coverage_sweep_source(r.provider_id),'evidence_id',r.evidence_id)); v_courses := v_courses || r.course_id; end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'date', r.d, 'campus', r.campus) || v_res
                                        || case when v_cs is not null then jsonb_build_object('calendar_date_dropped', v_cs) else '{}'::jsonb end);  -- CF-247 s2127
    k := v_res->>'outcome' || coalesce(':' || (v_res->>'reason'), '');
    v_n := jsonb_set(v_n, array[k], to_jsonb(coalesce((v_n->>k)::int, 0) + 1));
  end loop;
  v_pub := security.gdam_publish_v1(v_courses, 'courses', 'intakes');
  return jsonb_build_object('job', p_job, 'rows', v_out, 'counts', v_n, 'publish', v_pub,
    'readback', (select jsonb_build_object('sampled', coalesce(sum(z.n), 0), 'by_class', coalesce(jsonb_object_agg(z.c, z.n), '{}'::jsonb)) from (
                   select coalesce(b->>'class', '?') || coalesce(':' || (b->>'reason'), '') c, count(*) n
                     from (select security.intake_readback_v1((x->>'intake_id')::uuid) b
                             from jsonb_array_elements(v_out) x where x->>'outcome' = 'admitted' limit v_sample) s group by 1) z));
end $function$
;

do $post$
begin
  if pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure) not like '%r.d is not null and r.iv is distinct from ''true''::jsonb then%''dated_audience_not_proved''%' then
    raise exception 's2189 post-check: (iv) dated view check'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'fees' and rule_key = 'schedule_not_fee_year_patterns') then
    raise exception 's2189 post-check: (i) key'; end if;
end $post$;
