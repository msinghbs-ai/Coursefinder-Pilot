-- CF-247 s2123 Engine-ReaderGateMaintenance: Admit now creates the intake rows a signed read proves for a course with none (COORD-S1 release 111
-- §1, rescoped by release 113 §2 from S1-Build's 17:07 finding; MANDATE-ONDEMAND §3 and §5).
--   * Finding (live 21 Dec 17:07): the cycle's governed intake writer (security.reader_job_admit_intakes_v1) already inserts a row for each dated
--     entry of a signed read whose printed CRICOS is the course's own. Two gaps remain:
--       (a) the standalone Admit now intakes phase (security.admit_now_intakes_v1) only dates rows that already exist, so a chosen course with no
--           active intake row ends NO_INTAKE_ROW even when its newest signed read proves dated intakes;
--       (b) an entry that names one month and a year but no day ("January 2027") is held no_date, so the course gets no row at all.
--   * Fix:
--       - (b) the governed writer inserts a month-only entry as a month-only row: the month and year as printed, no start date (Rule B: a day is
--         never inferred from a month). Outcome month_only (not admitted: it is not a dated intake, not in the cycle's write ledger); an active row
--         of the same course, year and month (dated in that month, or undated and labelled with it) is unchanged. The month is recognised from
--         the twelve calendar month names (to_char), only when the entry's own period names exactly one.
--       - (a) the Admit now intakes phase, for each chosen course with no active intake row, takes the cycle writer's insert path: the newest
--         signed fields_v1 read of the course's bound page whose intakes were read, whose printed code is the course's own (GOLD2) and that does
--         not declare a non-international view, is admitted by security.reader_job_admit_intakes_v1 for that course only (fence claimed, scope
--         courses), with a receipt per row (admin_control_events intakes/admit_now_intake_insert). Dated rows count as filled; month-only rows are
--         held MONTH_ONLY_NO_DAY (row written, no day); every other writer outcome is held by its reason. It runs before the calendar date fill.
--     Locks, fences, identity, typed proofs, Layer 4 and publishing are the writer's own and unchanged. No catalogue value in code.
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or spend.
-- Replaces: NO_INTAKE_ROW for a chosen course whose newest signed read proves its intakes; the no_date hold of a month-only entry
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2123-admit-now-intake-rows-contract.spec.mjs; rolled-back database test supabase/tests/s2123_admit_now_intake_rows.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2123 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2123 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- (b) the governed intake writer: a month-only entry becomes a month-only row
select pg_temp.cf_edit_def('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure, 'a6ed3bcf113527ef546f1dcdf3c53a51',
  array[
$o1$v_courses uuid[] := '{}';$o1$,
$o2$    v_res := null; v_id := null; v_campus := null;$o2$,
$o3$    elsif r.d is null or r.y is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'no_date');$o3$],
  array[
$n1$v_courses uuid[] := '{}'; v_mon int;  -- CF-247 s2123$n1$,
$n2$    v_res := null; v_id := null; v_campus := null;
    -- CF-247 s2123 (release 111 §1(b)): the one calendar month the entry's own period names, if it names exactly one
    v_mon := (select min(m) from generate_series(1, 12) m
               where lower(coalesce(r.period, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1);$n2$,
$n3$    elsif r.d is null and r.y is not null and v_mon is not null then
      -- CF-247 s2123 (release 111 §1(b), 113 §2): a month-only entry is a month-only row, the month and year as printed, no day (Rule B: a day is
      -- never inferred from a month); an active row of the same year and month (dated in it, or undated and labelled with it) is unchanged
      if r.campus is not null then
        select cp.id into v_campus from catalogue.campuses cp where cp.provider_id = r.provider_id and cp.status = 'active' and lower(cp.name) = lower(r.campus) limit 1;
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
          else v_res := jsonb_build_object('outcome', 'month_only', 'intake_id', v_id, 'month', v_mon, 'year', r.y); v_courses := v_courses || r.course_id; end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    elsif r.d is null or r.y is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'no_date');$n3$]);

-- (a) the standalone Admit now intakes phase takes the cycle writer's insert path for a chosen course with no active intake row
select pg_temp.cf_edit_def('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure, '4e2ab5c8541c2d45e57d626fc7df55fa',
  array[
$o4$        v_rp_ids uuid[]; v_cal date[]; v_terms text[];  -- CF-247 s2111$o4$,
$o5$  -- then the empty dates the intake dates writer can fill (the course's page and the university's calendar; a day is never inferred)$o5$],
  array[
$n4$        v_rp_ids uuid[]; v_cal date[]; v_terms text[];  -- CF-247 s2111
        v_nr uuid[]; nj record; v_nf jsonb; v_nc uuid[]; v_w jsonb; w jsonb;  -- CF-247 s2123$n4$,
$n5$  -- CF-247 s2123 (release 111 §1(a), 113 §2): a chosen course with no active intake row takes the cycle writer's insert path. Its newest signed
  -- fields_v1 read of its bound page, when its intakes were read, its printed code is the course's own (GOLD2) and it does not declare a
  -- non-international view, is admitted by security.reader_job_admit_intakes_v1 for that course only (fence claimed, scope courses): dated rows
  -- are filled, a month-only row is held MONTH_ONLY_NO_DAY (written, no day), anything else is held by the writer's reason; one receipt per row
  v_nr := array(select x from unnest(p_courses) x where not exists (select 1 from catalogue.course_intakes i where i.course_id = x and i.status = 'active'));
  if cardinality(v_nr) > 0 then
    for nj in
      select z.job_id, array_agg(distinct z.course_id) courses
        from (select distinct on (g.course_id) g.course_id, r.job_id, r.output, c.course_code
                from pipeline.coverage_course_pages g
                join catalogue.courses c on c.id = g.course_id
                join pipeline.reader_job_item_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok'
               where g.course_id = any (v_nr) and g.status = 'bound' and g.evidence_id is not null
               order by g.course_id, r.recorded_at desc) z
       where z.output->>'intake_status' = 'read' and upper(coalesce(z.output->>'cricos', '')) = upper(z.course_code)
         and z.output->>'international_view' is distinct from 'false'
       group by z.job_id
    loop
      v_nf := security.mdg_governed_begin_v1('admit_now_rows:' || p_unit, nj.courses, array['intakes'], null);
      v_nc := array(select x::uuid from jsonb_array_elements_text(coalesce(v_nf->'claimed', '[]'::jsonb)) x);
      if coalesce(cardinality(nj.courses), 0) > coalesce(cardinality(v_nc), 0) then
        v := security.admit_now_hold_v1(v, 'HELD:FENCED', coalesce(cardinality(nj.courses), 0) - coalesce(cardinality(v_nc), 0));
      end if;
      if cardinality(v_nc) > 0 then
        v_w := security.reader_job_admit_intakes_v1(nj.job_id, v_nf || jsonb_build_object('scope_courses', to_jsonb(v_nc)));
        for w in select x from jsonb_array_elements(case when jsonb_typeof(v_w->'rows') = 'array' then v_w->'rows' else '[]'::jsonb end) x loop
          if w->>'outcome' in ('admitted', 'month_only') then
            insert into pipeline.admin_control_events (area, action, target, detail, actor)
            values ('intakes', 'admit_now_intake_insert', w->>'intake_id',
                    jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now', 'unit', p_unit, 'table', 'catalogue.course_intakes', 'field', 'intakes',
                                       'write', 'insert', 'row_id', w->>'intake_id', 'course_id', w->>'course_id', 'provider_id', p_provider, 'job', nj.job_id,
                                       'outcome', w->>'outcome', 'after', w - 'course_id', 'reversible', true,
                                       'reverse', jsonb_build_object('deactivate', w->>'intake_id'),
                                       'decision', 'COORD-S1 releases 111 §1 and 113 §2: a course with no intake row takes the rows its signed read proves'), p_actor);
            v_receipts := v_receipts + 1;
            if w->>'outcome' = 'admitted' then v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + 1));
            else v := security.admit_now_hold_v1(v, 'MONTH_ONLY_NO_DAY'); end if;
          elsif w->>'outcome' = 'unchanged' then v := jsonb_set(v, '{unchanged}', to_jsonb((v->>'unchanged')::int + 1));
          else v := security.admit_now_hold_v1(v, upper(coalesce(w->>'reason', w->>'outcome', 'held')));
          end if;
        end loop;
      end if;
      perform security.mdg_governed_end_v1(v_nf, 'admit_now_intake_rows');
    end loop;
  end if;
  -- then the empty dates the intake dates writer can fill (the course's page and the university's calendar; a day is never inferred)$n5$]);

-- read-back
do $rb$
declare w text := pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure);
        a text := pg_get_functiondef('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure);
begin
  if strpos(w, '''outcome'', ''month_only''') = 0 or strpos(w, ':page:month:') = 0 then raise exception 's2123 read-back: the writer does not keep a month-only row'; end if;
  if strpos(a, 'security.reader_job_admit_intakes_v1(nj.job_id') = 0 or strpos(a, 'admit_now_intake_insert') = 0 or strpos(a, 'MONTH_ONLY_NO_DAY') = 0 then
    raise exception 's2123 read-back: Admit now does not take the writer''s insert path for a course with no row'; end if;
  if strpos(a, 'v_nr := array(') > strpos(a, 'security.intake_dates_apply_v1(null, p_courses)') then
    raise exception 's2123 read-back: the insert must run before the calendar date fill'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2123 read-back: build drift is not empty'; end if;
end $rb$;
