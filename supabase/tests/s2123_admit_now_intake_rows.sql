-- CF-247 s2123 (COORD-S1 releases 111 §1 and 113 §2), rolled back. A course with a switched-on intakes module whose bound page's newest signed
-- fields_v1 reading prints its own code and dated intakes (none named; taken from the live store). Each case starts from the course with no active
-- intake row (its rows set inactive, their keys moved aside) and is undone:
--   (1) dated positive: Admit now intakes inserts at least two distinct dated rows through the governed writer, with exactly one reversible
--       receipt per row (a duplicated receipt, a missing receipt, and both receipts on one row with the total unchanged each fail the same check:
--       s2126, release 115 and 116 §1(d), QA HOLD #2464 21:20), no NO_INTAKE_ROW hold, and
--       each new row reads back for both consumers; run again (duplicate), nothing more is inserted and the active rows are the same;
--   (2) month-only: the reading names one month and a year and no day; the writer inserts a month-only row with no start date (outcome month_only,
--       receipt kept), and Admit now holds it MONTH_ONLY_NO_DAY, never as a dated fill;
--   (3) wrong identity: the reading prints another code: nothing is inserted, NO_INTAKE_ROW;
--   (4) wrong audience: the reading declares a non-international view: nothing is inserted, NO_INTAKE_ROW;
--   (5) lock: a manual intakes lock on the course: nothing is inserted.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
create or replace function pg_temp.s2123_one_each(p_course uuid, p_ids uuid[]) returns boolean language sql as $f$
  -- exactly one reversible admit_now_intake_insert receipt for each inserted row, and none for any other row of the course (this transaction)
  select coalesce(bool_and(q.n = 1), false)
         and not exists (select 1 from pipeline.admin_control_events a where a.area = 'intakes' and a.action = 'admit_now_intake_insert'
                          and a.detail->>'course_id' = p_course::text and a.created_at >= now() and not (a.target = any (p_ids::text[])))
    from (select z, (select count(*) from pipeline.admin_control_events a where a.area = 'intakes' and a.action = 'admit_now_intake_insert'
                       and a.target = z::text and (a.detail->>'reversible')::boolean and a.created_at >= now()) n
            from unnest(p_ids) z) q
$f$;

do $t$
declare c uuid; p uuid; code text; ev uuid; rv text; jb uuid; o jsonb; r jsonb; r2 jsonb; d date; y int; n int; n2 int; ids uuid[]; ids2 uuid[];
        k text; cand record; mon text; dids uuid[]; eid bigint; eid2 bigint;  -- s2126: dids, eid, eid2
begin
  for cand in
    select distinct on (g.course_id) g.course_id, co.provider_id, co.course_code, x.evidence_id, x.reader_version, x.job_id, x.output, x.recorded_at
      from pipeline.reader_job_item_results x
      join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
      join catalogue.courses co on co.id = g.course_id and co.lifecycle_status = 'active'
     where x.route = 'fields_v1' and x.status = 'ok' and x.recorded_at > now() - interval '7 days'  -- fixed: fixture search window
       and exists (select 1 from pipeline.mapping_module_state m where m.provider_id = co.provider_id and m.module = 'intakes' and m.active_version is not null)
       and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = co.id)
       and exists (select 1 from catalogue.course_intakes i where i.course_id = co.id and i.status = 'active')
     order by g.course_id, x.recorded_at desc
     limit 400  -- fixed: fixture sample size
  loop
    continue when cand.output->>'intake_status' is distinct from 'read' or upper(coalesce(cand.output->>'cricos', '')) <> upper(cand.course_code)
               or cand.output->'international_view' is distinct from 'true'::jsonb  -- s2126: JSON true only
               -- s2126: the result is fenced by its own job and current (no newer build, configuration or rule)
               or not exists (select 1 from pipeline.reader_job_items i where i.job_id = cand.job_id and i.evidence_id = cand.evidence_id and i.route = 'fields_v1'
                                 and i.result_reader_version = cand.reader_version and i.fenced)
               or coalesce(security.read_due_v1(cand.course_id, cand.evidence_id, 'fields_v1', 'intakes') ->> 'why', '')
                  in ('build_unconfirmed', 'build_superseded', 'module_switched_on', 'rules_changed');
    -- QA HOLD #2464 21:20 (release 116 §1(d)): at least two distinct dated entries, so the receipt proof runs on two inserted ids
    continue when (select count(distinct e->>'date') from jsonb_array_elements(case when jsonb_typeof(cand.output->'intakes') = 'array' then cand.output->'intakes' else '[]'::jsonb end) e
                    where e->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and e->>'year' ~ '^\d{4}$'
                      and security.intake_calendar_date_fault_v1(cand.course_id, cand.provider_id, e) is null) < 2;  -- s2127: not held by the calendar level scope
    -- the newest reading of the bound page is this one
    continue when exists (select 1 from pipeline.reader_job_item_results z join pipeline.coverage_course_pages g2 on g2.evidence_id = z.evidence_id and g2.status = 'bound'
                           where g2.course_id = cand.course_id and z.route = 'fields_v1' and z.status = 'ok' and z.recorded_at > cand.recorded_at);
    c := cand.course_id; p := cand.provider_id; code := cand.course_code; ev := cand.evidence_id; rv := cand.reader_version; jb := cand.job_id; o := cand.output;
    exit;
  end loop;
  if c is null then raise exception 'test setup: no course whose newest signed reading prints its own code and two or more dated intakes'; end if;
  select (e->>'date')::date, (e->>'year')::int into d, y from jsonb_array_elements(o->'intakes') e where e->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and e->>'year' ~ '^\d{4}$'
     and security.intake_calendar_date_fault_v1(c, p, e) is null limit 1;

  for k in select unnest(array['dated', 'month_only', 'wrong_identity', 'wrong_audience', 'lock']) loop
    begin
      update catalogue.course_intakes set status = 'inactive', source_intake_key = coalesce(source_intake_key, 'k') || ':s2123-aside'
       where course_id = c and status = 'active';
      if exists (select 1 from catalogue.course_intakes i where i.course_id = c and i.status = 'active') then raise exception 'test setup: the course still has an active row'; end if;
      if k = 'month_only' then
        mon := to_char(make_date(y, extract(month from d)::int, 1), 'FMMonth YYYY');
        update pipeline.reader_job_results set output = output || jsonb_build_object('intakes',
                 jsonb_build_array(jsonb_build_object('kind', 'month', 'period', mon, 'year', y::text, 'date', null, 'quote', mon)))
         where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
      elsif k = 'wrong_identity' then
        update pipeline.reader_job_results set output = output || jsonb_build_object('cricos', 'X' || code) where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
      elsif k = 'wrong_audience' then
        update pipeline.reader_job_results set output = output || jsonb_build_object('international_view', false) where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
      elsif k = 'lock' then
        insert into pipeline.manual_locks (entity, entity_id, field, mode, set_at) values ('course', c, 'intakes', 'value', now());
      end if;
      r := security.admit_now_intakes_v1(p, array[c], gen_random_uuid(), null);
      ids := array(select i.id from catalogue.course_intakes i where i.course_id = c and i.status = 'active' order by i.id);
      if k = 'dated' then
        if not exists (select 1 from catalogue.course_intakes i where i.id = any (ids) and i.start_date = d) then
          raise exception '(1) the dated intake % was not inserted: %', d, left(r::text, 600); end if;
        if coalesce((r->>'filled')::int, 0) < 1 or (r->'held') ? 'NO_INTAKE_ROW' or (r->'held_by_reason') ? 'NO_INTAKE_ROW' then
          raise exception '(1) the answer is not a fill: %', left(r::text, 600); end if;
        -- s2126 (release 115 and 116 §1(d)): exactly one reversible receipt for each inserted dated row, none for any other row
        dids := array(select i.id from catalogue.course_intakes i where i.id = any (ids) and i.start_date is not null
                        and i.source_intake_key ~ ':page:[0-9]{4}-[0-9]{2}-[0-9]{2}:' order by i.id);  -- the writer's dated inserts
        if cardinality(dids) < 2 then raise exception 's2123-setup: (1) % dated rows were inserted, the receipt proof needs two distinct ids: %', cardinality(dids), left(r::text, 600); end if;
        if not pg_temp.s2123_one_each(c, dids) then
          raise exception '(1) not exactly one reversible receipt per inserted row: % rows, receipts %', cardinality(dids),
            (select jsonb_agg(jsonb_build_object('target', a.target, 'reversible', a.detail->'reversible')) from pipeline.admin_control_events a
              where a.area = 'intakes' and a.action = 'admit_now_intake_insert' and a.detail->>'course_id' = c::text and a.created_at >= now()); end if;
        -- negative controls: a duplicated receipt fails the check, and so does a missing one
        select a.id into eid from pipeline.admin_control_events a where a.area = 'intakes' and a.action = 'admit_now_intake_insert' and a.target = dids[cardinality(dids)]::text
           and a.created_at >= now() limit 1;
        insert into pipeline.admin_control_events (area, action, target, detail, actor)
        select a.area, a.action, a.target, a.detail, a.actor from pipeline.admin_control_events a where a.id = eid returning id into eid2;
        if pg_temp.s2123_one_each(c, dids) then raise exception '(1) the receipt check passed a duplicated receipt'; end if;
        update pipeline.admin_control_events set action = 's2123-control' where id = eid2;
        if not pg_temp.s2123_one_each(c, dids) then raise exception '(1) the receipt check failed after the duplicate was set aside'; end if;
        update pipeline.admin_control_events set action = 's2123-control' where id = eid;
        if pg_temp.s2123_one_each(c, dids) then raise exception '(1) the receipt check passed a missing receipt'; end if;
        update pipeline.admin_control_events set action = 'admit_now_intake_insert' where id = eid;
        -- QA HOLD #2464 21:20: both receipts on one row (the second row's receipt moved onto the first), the total unchanged, must fail too
        select a.id into eid2 from pipeline.admin_control_events a where a.area = 'intakes' and a.action = 'admit_now_intake_insert' and a.target = dids[2]::text
           and a.created_at >= now() limit 1;
        update pipeline.admin_control_events set target = dids[1]::text where id = eid2;
        if pg_temp.s2123_one_each(c, dids) then raise exception '(1) the receipt check passed two receipts on one row and none on another'; end if;
        update pipeline.admin_control_events set target = dids[2]::text where id = eid2;
        if not pg_temp.s2123_one_each(c, dids) then raise exception '(1) the receipt check failed after the moved receipt was put back'; end if;
        select count(*) into n from pipeline.admin_control_events a where a.area = 'intakes' and a.action = 'admit_now_intake_insert' and a.detail->>'course_id' = c::text
           and a.created_at >= now();
        if exists (select 1 from unnest(ids) z where security.intake_readback_v1(z) ->> 'class' like 'not_showing%') then
          raise exception '(1) an inserted row does not read back for the consumers: %', (select jsonb_agg(security.intake_readback_v1(z)) from unnest(ids) z); end if;
        r2 := security.admit_now_intakes_v1(p, array[c], gen_random_uuid(), null);
        ids2 := array(select i.id from catalogue.course_intakes i where i.course_id = c and i.status = 'active' order by i.id);
        select count(*) into n2 from pipeline.admin_control_events a where a.area = 'intakes' and a.action = 'admit_now_intake_insert' and a.detail->>'course_id' = c::text and a.created_at >= now();
        if ids2 is distinct from ids or n2 <> n then raise exception '(1) a repeat run inserted again: % -> %, receipts % -> %', ids, ids2, n, n2; end if;
      elsif k = 'month_only' then
        -- s2126: the writer keeps the month-only row's receipt (month_only_insert) on the shared insert path
        if not exists (select 1 from pipeline.admin_control_events a where a.area = 'intakes' and a.action = 'month_only_insert' and a.detail->>'course_id' = c::text
                         and a.created_at >= now() and a.detail->>'start_date' is null
                         and exists (select 1 from catalogue.course_intakes i where i.id = (a.target)::uuid and i.intake_year = y and i.status = 'active')) then
          raise exception '(2) the month-only entry was not inserted as a month-only row: %', left(r::text, 600); end if;
        if coalesce((r->'held_by_reason'->>'MONTH_ONLY_NO_DAY'), r->'held'->>'MONTH_ONLY_NO_DAY') is null then
          raise exception '(2) a month-only row was not held MONTH_ONLY_NO_DAY: %', left(r::text, 600); end if;
      else
        if cardinality(ids) <> 0 then raise exception '(%) a row was inserted: % (%)', k, ids, left(r::text, 600); end if;
        if k <> 'lock' and coalesce(r->'held_by_reason'->>'NO_INTAKE_ROW', r->'held'->>'NO_INTAKE_ROW') is null then
          raise exception '(%) the course is not held NO_INTAKE_ROW: %', k, left(r::text, 600); end if;
      end if;
      raise exception 's2123-undo';
    exception when raise_exception then if sqlerrm <> 's2123-undo' then raise; end if;
    end;
  end loop;

  raise exception 'CF-DBTEST-PASSED s2123 (a course with no intake row takes its signed read''s dated rows with receipts and consumer read-back, once; two dated rows with one receipt each; a month-only entry is a month-only row held MONTH_ONLY_NO_DAY; wrong identity, wrong audience and a lock insert nothing)';
end $t$;
