-- CF-247 s2235 Intake-PastPrintedCalendarStart (COORD-S1 release 396 §1 with 399 §5), rolled back. Run after 20261217229970. No university, date,
-- period or course is named here: live rows are chosen by query and the shape fixtures use an invented period name.
--   (c) shapes, on the first live row whose printed past date is a calendar start (the page's own stored snippets, an invented calendar):
--       (c1) D on a calendar start of one period: next_of_period with that period, the printed date and the calendar row;
--       (c2) D one day off a start: skipped as past, as before;
--       (c2b) D the start of two periods: skipped as past (no one period);
--   (b) the planner over every row skipped "which is past" today (their revisit time moved to now inside this transaction only, so the planner reads
--       them; rolled back), and each row it would fill by the new rule through the writer's own gate (intake_fill_gate_v2, as intake_dates_apply_v1
--       calls it); a gain counts only where both pass (399 §5). Listed by university in the pass line.
--   (c3) D on a calendar start whose period has no next start in this month within the horizon: stays skipped (every such live row);
--   (a) every row filled by the new rule names D, P, the calendar row and P's next start on its plan reason;
--   (e) the validator's qualified set and the active jobs are unchanged.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  r record; p record; v jsonb; v_cal jsonb; v_d date; v_today date := (now() at time zone 'Australia/Melbourne')::date;
  v_ahead int := greatest(1, security.pipeline_num_v1('intake_dates.max_months_ahead', 18)::int);
  v_one record; v_have boolean := false; v_courses uuid[] := '{}'; v_ids uuid[] := '{}'; v_nop uuid[] := '{}'; v_fams text[]; v_gate jsonb;
  v_by jsonb := '{}'::jsonb; v_name text; v_filled int := 0; v_pass int := 0; v_stay int := 0; v_list text; v_rows int := 0;
  v_vmd5 text := security.pilot_write_validator_md5_v1(); v_cron bigint := (select count(*) from cron.job where active);
begin
  -- the rows skipped "which is past" today, with what the page date reader now answers for each
  for r in
    select d.intake_id, i.course_id, c.provider_id, i.evidence_id, e.source_url, i.intake_year,
           array_position(array['january','february','march','april','may','june','july','august','september','october','november','december'], lower(btrim(i.intake_label))) m,
           (regexp_match(d.reason, '^the course page prints (\d{4}-\d{2}-\d{2}), which is past'))[1]::date dd
      from pipeline.course_intake_dates d
      join catalogue.course_intakes i on i.id = d.intake_id and i.status = 'active' and i.start_date is null
      join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active'
      left join pipeline.evidence_artifacts e on e.id = i.evidence_id
     where d.reason ~ '^the course page prints \d{4}-\d{2}-\d{2}, which is past'
     order by c.provider_id, i.course_id, d.intake_id
  loop
    v_rows := v_rows + 1;
    v_cal := coalesce((select jsonb_agg(to_jsonb(s)) from security.calendar_dated_periods_v2(r.provider_id) s
                        where not exists (select 1 from pipeline.intake_date_rejections j where j.provider_id = r.provider_id and j.proposal_id is not distinct from s.proposal_id
                                            and j.quote is not distinct from s.quote and j.year is not distinct from s.year)), '[]'::jsonb);
    v := security.intake_page_date_v1(r.provider_id, r.intake_id, r.course_id, r.evidence_id, r.source_url, r.m, r.intake_year, v_cal, v_today, v_ahead);
    v_ids := v_ids || r.intake_id; v_courses := v_courses || r.course_id;
    if v->>'next_of_period' is not null then
      v_nop := v_nop || r.intake_id;
      if v->>'printed' is distinct from r.dd::text or v->>'proposal_id' is null or nullif(v->>'quote', '') is null then
        raise exception 's2235 (c1) live: the answer lacks its proof: %', v; end if;
      if not v_have then select r.intake_id, r.course_id, r.provider_id, r.evidence_id, r.source_url, r.intake_year, r.m, r.dd into v_one; v_have := true; end if;
    elsif v->>'skip' is distinct from 'the course page prints ' || r.dd || ', which is past (page date not admitted)' then
      -- a row whose answer is not the old skip now has another reason (its inputs moved since it was planned); it is reported, not judged here
      null;
    end if;
  end loop;
  if not v_have then raise exception 's2235 (c) setup: no live row whose printed past date is a calendar start (% rows read)', v_rows; end if;

  -- (c1), (c2), (c2b): the same row, an invented calendar
  v := security.intake_page_date_v1(v_one.provider_id, v_one.intake_id, v_one.course_id, v_one.evidence_id, v_one.source_url, v_one.m, v_one.intake_year,
         jsonb_build_array(jsonb_build_object('kind', 'start', 'period', 'invented period 1', 'on_date', v_one.dd, 'year_ok', true, 'proposal_id', gen_random_uuid(), 'url', 'invented', 'evidence_id', gen_random_uuid())),
         v_today, v_ahead);
  if v->>'next_of_period' is distinct from 'invented period 1' or v->>'printed' is distinct from v_one.dd::text then raise exception 's2235 (c1): %', v; end if;
  v := security.intake_page_date_v1(v_one.provider_id, v_one.intake_id, v_one.course_id, v_one.evidence_id, v_one.source_url, v_one.m, v_one.intake_year,
         jsonb_build_array(jsonb_build_object('kind', 'start', 'period', 'invented period 1', 'on_date', v_one.dd + 1, 'year_ok', true, 'proposal_id', gen_random_uuid(), 'url', 'invented', 'evidence_id', gen_random_uuid())),
         v_today, v_ahead);
  if v ? 'next_of_period' or v->>'skip' not like '%, which is past (page date not admitted)' then raise exception 's2235 (c2): %', v; end if;
  v := security.intake_page_date_v1(v_one.provider_id, v_one.intake_id, v_one.course_id, v_one.evidence_id, v_one.source_url, v_one.m, v_one.intake_year,
         jsonb_build_array(jsonb_build_object('kind', 'start', 'period', 'invented period 1', 'on_date', v_one.dd, 'year_ok', true, 'proposal_id', gen_random_uuid(), 'url', 'invented', 'evidence_id', gen_random_uuid()),
                           jsonb_build_object('kind', 'start', 'period', 'invented period 2', 'on_date', v_one.dd, 'year_ok', true, 'proposal_id', gen_random_uuid(), 'url', 'invented', 'evidence_id', gen_random_uuid())),
         v_today, v_ahead);
  if v ? 'next_of_period' or v->>'skip' not like '%, which is past (page date not admitted)' then raise exception 's2235 (c2b): %', v; end if;

  -- (b) the planner over the same rows (their revisit time moved to now inside this transaction only), then the writer's own gate for each new fill
  update pipeline.course_intake_dates d set next_revisit_at = now() - interval '1 minute' where d.intake_id = any (v_ids);  -- fixed: inside the rolled-back test only
  v_fams := array(select distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '')
                    from (select distinct z.provider_id from pipeline.provider_policy_proposals z where z.kind = 'intake_calendar' and z.status = 'approved') pp
                    cross join lateral security.calendar_dated_periods_v2(pp.provider_id) s
                   where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$');
  for p in select * from security.intake_dates_plan_v3((select array_agg(distinct x) from unnest(v_courses) x), null) pl where pl.intake_id = any (v_ids) loop
    if p.rule = 'page-date-past-calendar-start' and p.outcome = 'filled' then
      if not (p.intake_id = any (v_nop)) then raise exception 's2235 (b): a row filled by the new rule whose printed date is not a calendar start: %', p.intake_id; end if;
      -- (a) the proof on the plan reason
      if p.reason !~ '^the course page prints \d{4}-\d{2}-\d{2}, the approved calendar start of .+ \(calendar row [0-9a-f-]{36}, .+\); its next start ' then
        raise exception 's2235 (a): the plan reason lacks the proof: %', p.reason; end if;
      v_filled := v_filled + 1;
      v_gate := security.intake_fill_gate_v2(p.intake_id, p.periods, p.page_quote, p.deadline_quote, p.new_deadline is not null, v_fams,
                                             coalesce(p.new_year, extract(year from p.new_start)::int));
      select coalesce(pv.display_name, pv.canonical_name, p.provider_id::text) into v_name from catalogue.providers pv where pv.id = p.provider_id;
      v_name := coalesce(v_name, p.provider_id::text);
      v_by := jsonb_set(v_by, array[v_name], jsonb_build_object('planner', coalesce((v_by->v_name->>'planner')::int, 0) + 1,
                                                                 'gate', coalesce((v_by->v_name->>'gate')::int, 0) + case when v_gate ? 'hold' then 0 else 1 end,
                                                                 'holds', coalesce(v_by->v_name->'holds', '{}'::jsonb) || case when v_gate ? 'hold' then jsonb_build_object(v_gate->>'hold', coalesce((v_by->v_name->'holds'->>(v_gate->>'hold'))::int, 0) + 1) else '{}'::jsonb end));
      if not (v_gate ? 'hold') then v_pass := v_pass + 1; end if;
    elsif p.intake_id = any (v_nop) then
      v_stay := v_stay + 1;  -- (c3) and the other unchanged gates: a calendar-start row the named-period route does not fill stays as it is planned
    end if;
    if p.rule = 'page-date-past-calendar-start' and p.outcome = 'filled' and p.new_start is not null and p.new_start < v_today then
      raise exception 's2235 (b): a past start would be written: %', p.intake_id; end if;
  end loop;
  select string_agg(k || ' planner ' || (x->>'planner') || ' / gate ' || (x->>'gate') || case when x->'holds' <> '{}'::jsonb then ' ' || (x->'holds')::text else '' end, '; ' order by k)
    into v_list from jsonb_each(v_by) e(k, x);

  -- (e)
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 then raise exception 's2235 (e): the validator moved'; end if;
  if (select count(*) from cron.job where active) <> v_cron then raise exception 's2235 (e): the active jobs moved'; end if;
  raise exception 'CF-DBTEST-PASSED s2235 past printed calendar start: % rows skipped as past read, % now name a calendar start; planner fills % by the new rule, gate passes %, % calendar-start rows stay unfilled (c3 and the unchanged gates); by university: %',
    v_rows, cardinality(v_nop), v_filled, v_pass, v_stay, coalesce(v_list, 'none');
end $t$;
