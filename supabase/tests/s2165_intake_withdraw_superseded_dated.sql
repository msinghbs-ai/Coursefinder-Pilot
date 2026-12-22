-- CF-247 s2165 The governed intake withdraw-by-read route proves a superseded dated start (COORD-S1 release 145, P0, 23 Dec 2026 01:58), rolled
-- back. The row is the one release 145 names, by its id prefix; the course's other active rows are the controls.
--   (1) refusals on the named row, each undone, each leaving the row active with a refusal event:
--       (a) an entry on the row's own date (no_fault_proved);
--       (b) a month-only entry in the row's month (no_fault_proved);
--       (c) the read's entries in the row's month with no printed day in their quotes (no_fault_proved);
--       (d) the row naming a campus that no entry in its month names (no_fault_proved);
--   (2) the row naming the campus that an entry in its month names is withdrawn (undone);
--   (3) the course's other active rows are refused: a dated row the read prints on its date, and an undated row whose month is on the read;
--   (4) the named row, as it stands, is withdrawn: status withdrawn, fault_kind superseded naming the printed dates, a reversible
--       intake_withdraw_by_read receipt keeping the old row, both consumers answered and no longer showing the withdrawn date;
--   (5) a second call answers already, with the first event.
-- A missing prerequisite fails the test (s2165-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare r0 uuid; ir catalogue.course_intakes; c catalogue.courses; r jsonb; k text; v_job uuid; v_ev uuid; v_bound uuid; v_out jsonb;
        v_cp_hit uuid; v_cp_miss uuid; o record; n int := 0; v_ctl int := 0;
begin
  select x.id into r0 from catalogue.course_intakes x where left(x.id::text, 8) = 'e40349be' and x.status = 'active';
  if r0 is null then raise exception 's2165-setup: the named row is not active'; end if;
  select * into ir from catalogue.course_intakes where id = r0;
  if ir.start_date is null then raise exception 's2165-setup: the named row has no date'; end if;
  select * into c from catalogue.courses where id = ir.course_id;
  select g.evidence_id into v_bound from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound';
  -- the read the route will use (newest fenced fields_v1 read of the row's bytes or the bound copy)
  select r.job_id, r.evidence_id, r.output into v_job, v_ev, v_out
    from pipeline.reader_job_results r join pipeline.evidence_artifacts a on a.id = r.evidence_id and r.evidence_sha256 = a.content_hash
   where r.evidence_id in (ir.evidence_id, v_bound) and r.route = 'fields_v1' and r.status = 'ok'
     and exists (select 1 from pipeline.reader_job_items it where it.job_id = r.job_id and it.evidence_id = r.evidence_id and it.route = r.route
                   and it.result_reader_version = r.reader_version and it.fenced)
   order by r.recorded_at desc limit 1;
  if v_job is null then raise exception 's2165-setup: the named row has no signed read'; end if;
  if not exists (select 1 from jsonb_array_elements(v_out -> 'intakes') x
                  where x ->> 'kind' = 'dated' and pg_input_is_valid(x ->> 'date', 'date')
                    and date_trunc('month', (x ->> 'date')::date) = date_trunc('month', ir.start_date) and (x ->> 'date')::date <> ir.start_date) then
    raise exception 's2165-setup: the read prints no other date in the row''s month';
  end if;
  -- a campus of the university that an entry of the row's month names, and one that none names (by name, from the live register)
  select cp.id into v_cp_miss from catalogue.campuses cp
   where cp.provider_id = c.provider_id
     and not exists (select 1 from jsonb_array_elements(v_out -> 'intakes') x where lower(btrim(x ->> 'campus')) = lower(btrim(cp.name)))
   order by cp.id limit 1;
  select cp.id into v_cp_hit from catalogue.campuses cp where cp.provider_id = c.provider_id and cp.id <> v_cp_miss order by cp.id limit 1;
  if v_cp_miss is null or v_cp_hit is null then raise exception 's2165-setup: the university has fewer than two campuses'; end if;

  -- (1) refusals
  for k in select unnest(array['own_date', 'month_only', 'day_not_printed', 'campus_not_named']) loop
    begin
      if k = 'own_date' then
        update pipeline.reader_job_results set output = output || jsonb_build_object('intakes', (output -> 'intakes')
               || jsonb_build_array(jsonb_build_object('date', ir.start_date, 'kind', 'dated', 'year', extract(year from ir.start_date)::int,
                                                        'quote', 's2165 ' || to_char(ir.start_date, 'DD-MM-YYYY'), 'campus', null, 'period', null)))
         where job_id = v_job and evidence_id = v_ev and route = 'fields_v1';
      elsif k = 'month_only' then
        update pipeline.reader_job_results set output = output || jsonb_build_object('intakes', (output -> 'intakes')
               || jsonb_build_array(jsonb_build_object('date', null, 'kind', 'month', 'year', extract(year from ir.start_date)::int,
                                                        'quote', to_char(ir.start_date, 'FMMonth'), 'campus', null, 'period', to_char(ir.start_date, 'FMMonth'))))
         where job_id = v_job and evidence_id = v_ev and route = 'fields_v1';
      elsif k = 'day_not_printed' then
        update pipeline.reader_job_results x set output = x.output || jsonb_build_object('intakes', (
                 select jsonb_agg(case when pg_input_is_valid(e ->> 'date', 'date')
                                        and date_trunc('month', (e ->> 'date')::date) = date_trunc('month', ir.start_date)
                                       then e || jsonb_build_object('quote', to_char(ir.start_date, 'FMMonth'))
                                       else e end)
                   from jsonb_array_elements(x.output -> 'intakes') e))
         where x.job_id = v_job and x.evidence_id = v_ev and x.route = 'fields_v1';
      else
        update catalogue.course_intakes set campus_id = v_cp_miss where id = r0;
      end if;
      r := security.intake_withdraw_by_read_v1(r0, 's2165 rolled-back test', 's1-build-test');
      if r ->> 'refused' is distinct from 'no_fault_proved' then raise exception '(1) % was not refused no_fault_proved: %', k, r; end if;
      if (select status from catalogue.course_intakes where id = r0) <> 'active' then raise exception '(1) % a refusal changed the row', k; end if;
      if not exists (select 1 from pipeline.admin_control_events a where a.action = 'intake_withdraw_by_read_refused' and a.target = r0::text
                       and a.detail ->> 'reason' = 'no_fault_proved' and a.detail ->> 'note' = 's2165 rolled-back test') then
        raise exception '(1) % no refusal event', k;
      end if;
      n := n + 1;
      raise exception using errcode = 'P0002', message = 's2165-undo';
    exception when sqlstate 'P0002' then null;
    end;
  end loop;
  if n <> 4 then raise exception '(1) % of 4 refusals proved', n; end if;

  -- (2) the row naming a campus that an entry of its month names is withdrawn
  begin
    update catalogue.course_intakes set campus_id = v_cp_hit where id = r0;
    update pipeline.reader_job_results x set output = x.output || jsonb_build_object('intakes', (
             select jsonb_agg(case when pg_input_is_valid(e ->> 'date', 'date')
                                    and date_trunc('month', (e ->> 'date')::date) = date_trunc('month', ir.start_date)
                                    and e = (select f from jsonb_array_elements(x.output -> 'intakes') f
                                              where pg_input_is_valid(f ->> 'date', 'date')
                                                and date_trunc('month', (f ->> 'date')::date) = date_trunc('month', ir.start_date) limit 1)
                                   then e || jsonb_build_object('campus', (select cp.name from catalogue.campuses cp where cp.id = v_cp_hit))
                                   else e end)
               from jsonb_array_elements(x.output -> 'intakes') e))
     where x.job_id = v_job and x.evidence_id = v_ev and x.route = 'fields_v1';
    r := security.intake_withdraw_by_read_v1(r0, 's2165 rolled-back test', 's1-build-test');
    if (r ->> 'withdrawn')::boolean is not true or r ->> 'fault_kind' <> 'superseded' then raise exception '(2) the named campus row was not withdrawn: %', r; end if;
    raise exception using errcode = 'P0002', message = 's2165-undo';
  exception when sqlstate 'P0002' then null;
  end;

  -- (3) the course's other active rows are refused and stay active
  for o in select x.id from catalogue.course_intakes x where x.course_id = c.id and x.status = 'active' and x.id <> r0 order by x.id loop
    r := security.intake_withdraw_by_read_v1(o.id, 's2165 rolled-back test', 's1-build-test');
    if (r ->> 'withdrawn')::boolean is not false then raise exception '(3) control row % was withdrawn: %', o.id, r; end if;
    if (select status from catalogue.course_intakes where id = o.id) <> 'active' then raise exception '(3) control row % changed', o.id; end if;
    v_ctl := v_ctl + 1;
  end loop;
  if v_ctl = 0 then raise exception 's2165-setup: the course has no other active row'; end if;

  -- (4) the named row, as it stands, is withdrawn as superseded
  r := security.intake_withdraw_by_read_v1(r0, 's2165 rolled-back test', 's1-build-test');
  if (r ->> 'withdrawn')::boolean is not true then raise exception '(4) the named row was not withdrawn: %', r; end if;
  if r ->> 'fault_kind' <> 'superseded' then raise exception '(4) the fault is not superseded: %', r; end if;
  if (select status from catalogue.course_intakes where id = r0) <> 'withdrawn' then raise exception '(4) the row is still active'; end if;
  if not exists (select 1 from pipeline.admin_control_events a where a.id = (r ->> 'event')::bigint and a.action = 'intake_withdraw_by_read'
                   and a.detail ->> 'reversible' = 'true' and a.detail -> 'before' ->> 'id' = r0::text and a.detail ->> 'fault_kind' = 'superseded'
                   and jsonb_array_length(a.detail -> 'superseded_by') > 0) then
    raise exception '(4) no reversible receipt keeping the old row and naming the printed dates';
  end if;
  if (r #>> '{consumers,website_answered}')::boolean is not true or (r #>> '{consumers,zoho_answered}')::boolean is not true
     or (r #>> '{consumers,website_shows_withdrawn}')::boolean is not false or (r #>> '{consumers,zoho_shows_withdrawn}')::boolean is not false
     or (r #>> '{consumers,ok}')::boolean is not true then
    raise exception '(4) consumers not read back clean: %', r -> 'consumers';
  end if;
  -- the printed date that supersedes the row is still shown on both consumers
  if not exists (select 1 from jsonb_array_elements(public.website_v3_course(c.course_code, 'IN') #> '{item,intakes}') t
                  where t ->> 'start_date' in (select jsonb_array_elements_text(r -> 'superseded_by')))
     or not exists (select 1 from jsonb_array_elements(public.zoho_v3_course(c.course_code) #> '{item,intakes}') t
                  where t ->> 'start_date' in (select jsonb_array_elements_text(r -> 'superseded_by'))) then
    raise exception '(4) a consumer no longer shows the printed date that supersedes the row';
  end if;

  -- (5) a second call answers already
  r := security.intake_withdraw_by_read_v1(r0, 's2165 rolled-back test', 's1-build-test');
  if (r ->> 'already')::boolean is not true then raise exception '(5) the second call did not answer already: %', r; end if;

  raise exception 'CF-DBTEST-PASSED s2165: % refusals, campus named and withdrawn, % control rows refused, row withdrawn as superseded (%), second call already',
    n, v_ctl, r;
end $t$;
