-- CF-247 s2189 (COORD-S1 release 212 §2 case 4): fees.schedule_not_fee_year_patterns, rolled back. No university, word, month or year is written here
-- except an invented pattern for an invented phrase, set and read inside this transaction only.
--   (1) the key is registered as an optional regular expression list with no value at any scope;
--   (2) a pattern that does not compile is refused by security.reader_rule_check_v1;
--   (3) a pattern that compiles is accepted by the check;
--   (4) part (iv), release 215 §4: the Admit now intake writer holds a dated start whose read does not prove the international view
--       (dated_audience_not_proved), before any campus lookup or write, and its month-only rule is unchanged; measured on live reads of the last
--       14 days: dated start readings by the read's international view (the ones not true are those now held), printed with the marker.
--   (5) s2196 (COORD-S1 releases 235 §1 (c) and 237 §2; S3-Build QA HOLD on #2569, 26 Dec 10:18:52): the intake writer itself, on a rolled-back
--       dated fixture. A course whose bound page's newest signed, current, international fields_v1 reading prints its own code and a dated start
--       (taken from the live store, none named) has its active starts set aside and its reading cut to that one dated start, then:
--         iv_false, iv_absent, iv_string (international_view false, absent, the string "true"): security.reader_job_admit_intakes_v1 holds the
--         start as dated_audience_not_proved, and neither it nor Admit now (security.admit_now_intakes_v1) writes a row or a receipt;
--         iv_true (JSON true, the signed date otherwise valid): Admit now writes exactly one active row for that date and one governed receipt
--         (admin_control_events intakes/admit_now_intake_insert) for it.
--       Each case is undone inside the test (raise s2196-undo). A missing prerequisite fails the test (s2196-setup).
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare k pipeline.reader_rule_keys%rowtype; v_refused boolean := false; d text; m jsonb;
        cand record; c uuid; p uuid; ev uuid; rv text; jb uuid; o jsonb; e jsonb; sd date; cs text; w jsonb; r jsonb; ids uuid[]; row_id uuid; v_rc int;
        held text[]; v_cases text := '';
begin
  select * into k from pipeline.reader_rule_keys where field = 'fees' and rule_key = 'schedule_not_fee_year_patterns';
  if k.field is null then raise exception 's2189: the key is not registered'; end if;
  if k.value_kind <> 'regex_list' or coalesce(k.min_items, 0) <> 0 then raise exception 's2189: the key kind is % (min %)', k.value_kind, k.min_items; end if;
  if exists (select 1 from pipeline.reader_rules r where r.field = 'fees' and r.rule_key = 'schedule_not_fee_year_patterns') then
    raise exception 's2189: a value is set'; end if;
  begin perform security.reader_rule_check_v1('fees', 'schedule_not_fee_year_patterns', '["(unclosed"]'::jsonb, null);
  exception when others then v_refused := true; end;
  if not v_refused then raise exception 's2189: a pattern that does not compile was accepted'; end if;
  perform security.reader_rule_check_v1('fees', 'schedule_not_fee_year_patterns', '["issued on"]'::jsonb, null);
  d := pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure);
  if d not like '%elsif r.d is not null and r.iv is distinct from ''true''::jsonb then%''dated_audience_not_proved''%' then
    raise exception 's2189 (4): the dated view check is missing'; end if;
  if position('dated_audience_not_proved' in d) > position('v_campus := security.intake_named_campus_v1' in d) then
    raise exception 's2189 (4): the dated view check comes after a campus lookup or write'; end if;
  if d not like '%''month_only_audience_not_proved''%' then raise exception 's2189 (4): the month-only rule changed'; end if;
  select coalesce(jsonb_object_agg(iv, n), '{}'::jsonb) into m from (
    select coalesce(res.output->>'international_view', 'null') iv, count(*) n
      from pipeline.reader_job_item_results res
      join pipeline.reader_jobs j on j.id = res.job_id and j.route in ('fields_v1', 'crawl_page', 'reparse')
      cross join lateral jsonb_array_elements(res.output->'intakes') x(v)
     where res.status = 'ok' and res.output->>'intake_status' = 'read' and jsonb_typeof(res.output->'intakes') = 'array'
       and res.recorded_at > now() - interval '14 days' and x.v->>'date' is not null and pg_input_is_valid(x.v->>'date', 'date')
     group by 1) z;  -- fixed: a two-week read-only measure window for the ITEM
  -- (5) s2196: the writer on a rolled-back dated fixture (the candidate search is s2126's, read-only)
  for cand in
    select z.* from (
      select distinct on (g.course_id) g.course_id, co.provider_id, x.evidence_id, x.reader_version, x.job_id, x.output,
             exists (select 1 from pipeline.reader_job_items i where i.job_id = x.job_id and i.evidence_id = x.evidence_id and i.route = x.route
                       and i.result_reader_version = x.reader_version and i.fenced) signed, co.course_code
        from pipeline.coverage_course_pages g
        join pipeline.evidence_artifacts ea on ea.id = g.evidence_id
        join catalogue.courses co on co.id = g.course_id and co.lifecycle_status = 'active'
        join pipeline.reader_job_results x on x.evidence_id = g.evidence_id and x.route = 'fields_v1' and x.status = 'ok' and x.evidence_sha256 = ea.content_hash
       where g.status = 'bound' and x.recorded_at > now() - interval '14 days'  -- fixed: fixture search window
         and exists (select 1 from pipeline.mapping_module_state ms where ms.provider_id = co.provider_id and ms.module = 'intakes' and ms.active_version is not null)
         and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = co.id)
       order by g.course_id, x.recorded_at desc) z
     where z.signed and z.output->>'intake_status' = 'read' and upper(coalesce(z.output->>'cricos', '')) = upper(z.course_code)
       and z.output->'international_view' = 'true'::jsonb
       and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(z.output->'intakes') = 'array' then z.output->'intakes' else '[]'::jsonb end) x0
                    where x0->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and x0->>'year' ~ '^\d{4}$' and nullif(btrim(x0->>'campus'), '') is null)
     limit 400  -- fixed: fixture sample size
  loop
    continue when coalesce(security.read_due_v1(cand.course_id, cand.evidence_id, 'fields_v1', 'intakes') ->> 'why', '')
                  in ('build_unconfirmed', 'build_superseded', 'module_switched_on', 'rules_changed');
    continue when not exists (select 1 from pipeline.reader_job_manifests mf where mf.job_id = cand.job_id);
    select x0 into e from jsonb_array_elements(cand.output->'intakes') x0
     where x0->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and x0->>'year' ~ '^\d{4}$' and nullif(btrim(x0->>'campus'), '') is null
       and security.intake_calendar_date_fault_v1(cand.course_id, cand.provider_id, x0) is null
       and (x0->>'kind' is distinct from 'month' or lower(coalesce(x0->>'quote', '')) ~ ('\m' || lower(to_char((x0->>'date')::date, 'FMMonth')) || '\M'))
     limit 1;
    continue when e is null;
    continue when exists (select 1 from catalogue.course_intakes w0 where w0.course_id = cand.course_id and w0.status = 'withdrawn'
                            and w0.start_date = (e->>'date')::date and w0.evidence_id = cand.evidence_id);
    c := cand.course_id; p := cand.provider_id; ev := cand.evidence_id; rv := cand.reader_version; jb := cand.job_id; o := cand.output; sd := (e->>'date')::date;
    exit;
  end loop;
  if c is null then raise exception 's2196-setup: no course whose newest signed, current, international reading prints its own code and a dated start'; end if;

  foreach cs in array array['iv_false', 'iv_absent', 'iv_string', 'iv_true'] loop
    begin
      -- every start of the course set aside (active ones inactive, every key moved), and no calendar date fill (the row's date comes from the read)
      update catalogue.course_intakes set status = case when status = 'active' then 'inactive' else status end,
             source_intake_key = coalesce(source_intake_key, 'k') || ':s2196-aside'
       where course_id = c;
      update pipeline.platform_toolset_settings set value = to_jsonb(false) where toolset_key = 'pipeline' and key = 'intake_dates.apply_enabled';
      -- the reading cut to the one dated start, with the case's international view
      update pipeline.reader_job_results set output = case cs when 'iv_absent' then (o - 'international_view') || jsonb_build_object('intakes', jsonb_build_array(e))
                                                              when 'iv_string' then o || jsonb_build_object('intakes', jsonb_build_array(e), 'international_view', 'true')
                                                              when 'iv_false' then o || jsonb_build_object('intakes', jsonb_build_array(e), 'international_view', false)
                                                              else o || jsonb_build_object('intakes', jsonb_build_array(e), 'international_view', true) end
       where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
      if not found then raise exception 's2196-setup: the reading is not found'; end if;
      if cs <> 'iv_true' then
        -- the writer itself (no fence: the job's own scope), its rows for this course only
        w := security.reader_job_admit_intakes_v1(jb, null);
        held := array(select x->>'reason' from jsonb_array_elements(case when jsonb_typeof(w->'rows') = 'array' then w->'rows' else '[]'::jsonb end) x
                       where x->>'course_id' = c::text);
        if cardinality(held) = 0 or exists (select 1 from jsonb_array_elements(w->'rows') x where x->>'course_id' = c::text
                                              and not (x->>'outcome' = 'held' and x->>'reason' = 'dated_audience_not_proved')) then
          raise exception 's2196 (5) %: the writer did not hold the dated start as dated_audience_not_proved: %', cs, left(w::text, 600); end if;
        if not exists (select 1 from jsonb_array_elements(w->'rows') w0 where w0->>'course_id' = c::text and w0->>'reason' = 'dated_audience_not_proved') then
          raise exception 's2196 (5) %: no row names dated_audience_not_proved', cs; end if;
        r := security.admit_now_intakes_v1(p, array[c], gen_random_uuid(), null);
        if exists (select 1 from catalogue.course_intakes i where i.course_id = c and i.status = 'active') then
          raise exception 's2196 (5) %: a row was written: %', cs, left(r::text, 600); end if;
        if exists (select 1 from pipeline.admin_control_events a where a.area = 'intakes' and a.action in ('admit_now_intake_insert', 'month_only_insert')
                     and a.detail->>'course_id' = c::text and a.created_at >= now()) then
          raise exception 's2196 (5) %: a receipt was written for a held start', cs; end if;
      else
        r := security.admit_now_intakes_v1(p, array[c], gen_random_uuid(), null);
        ids := array(select i.id from catalogue.course_intakes i where i.course_id = c and i.status = 'active' order by i.id);
        if cardinality(ids) <> 1 then raise exception 's2196 (5) iv_true: % active rows, not one: %', cardinality(ids), left(r::text, 600); end if;
        select i.id into row_id from catalogue.course_intakes i where i.id = ids[1] and i.start_date = sd;
        if row_id is null then raise exception 's2196 (5) iv_true: the row is not the signed date %', sd; end if;
        select count(*) into v_rc from pipeline.admin_control_events a where a.area = 'intakes' and a.action = 'admit_now_intake_insert' and a.target = row_id::text;
        if v_rc <> 1 then raise exception 's2196 (5) iv_true: % governed receipts for the row, not one', v_rc; end if;
      end if;
      v_cases := v_cases || cs || ' ';
      raise exception 's2196-undo';
    exception when raise_exception then if sqlerrm <> 's2196-undo' then raise; end if;
    end;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2189 dated readings by view (14 days): %; s2196 writer fixture (course %, job %, start %): % passed', m, c, jb, sd, btrim(v_cases);
end $t$;
