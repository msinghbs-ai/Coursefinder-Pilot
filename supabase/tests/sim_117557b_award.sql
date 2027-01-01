-- Simulation of UPDATE-CYCLE-V743.md section 7, line 6 (and 7 and 8 for awards), on course 117557B after #2723 (COORD-S1 release 542). Live functions; everything is rolled back. Not part of a pull request.
set local statement_timeout = '110s';
do $t$
declare c record; x record; r jsonb; v_out text := ''; ev bigint; v_later date := (current_date + interval '11 months')::date; v_done int := 0; v_was jsonb; w int; z int; t0 timestamptz := clock_timestamp();
begin
  select k.id, k.stable_key into strict c from catalogue.courses k join catalogue.course_identifiers i on i.course_id = k.id where i.identifier = '117557B' and k.lifecycle_status = 'active' limit 1;
  for x in select s.id, s.stable_key, s.name, s.application_close_date d, sp.read_status from scholarship.scholarships s left join pipeline.scholarship_pages sp on sp.scholarship_id = s.id
            where s.publication_status = 'published' and s.application_close_date is not null and position(s.stable_key in public.website_v3_course(c.stable_key)::text) > 0 order by (sp.read_status = 'read') desc nulls last, s.name loop
    exit when v_done >= 2 or clock_timestamp() - t0 > interval '80 seconds';
    begin
      select max(id) into ev from pipeline.admin_control_events;
      -- 7: an open award is left alone
      r := security.scholarship_close_named_v1(array[x.id], 'simulation 117557B, rolled back', false);
      if r #>> '{rows,0,outcome}' <> 'NOT_CLOSED' or exists (select 1 from pipeline.admin_control_events e where e.id > ev and e.area = 'scholarships') then v_out := v_out || format(' [%s: open award answered %s]', x.name, r #>> '{rows,0,outcome}'); end if;
      -- 6, first half: its closing date was yesterday
      update scholarship.scholarships s set application_close_date = current_date - 1 where s.id = x.id;
      update scholarship.application_windows a set closes_at = now() - interval '1 day' where a.scholarship_id = x.id and a.closes_at >= now();
      update pipeline.scholarship_pages sp set facts = jsonb_set(sp.facts, '{dates,close}', jsonb_build_object('date', current_date - 1, 'text', 'simulated', 'precision', 'day')) where sp.scholarship_id = x.id and jsonb_typeof(sp.facts->'dates') = 'object';
      r := security.scholarship_close_named_v1(array[x.id], 'simulation 117557B, rolled back', false);
      w := (position(x.stable_key in public.website_v3_course(c.stable_key)::text) > 0)::int;
      v_out := v_out || format(' | mapped courses %s, waiting for the queue: %s', (select count(*) from scholarship.course_mappings m where m.scholarship_id = x.id and m.mapping_state = 'mapped'), w = 1);
      perform security.gdam_publish_v1(array[c.id], 'courses', 'scholarships');  -- what the every-minute queue does for an award with more courses than one call takes
      w := (position(x.stable_key in public.website_v3_course(c.stable_key)::text) > 0)::int; z := (position(x.stable_key in public.zoho_v3_course(c.stable_key)::text) > 0)::int;
      v_out := v_out || format(' | "%s": closed %s, on the course page website %s zoho %s', x.name, r #>> '{rows,0,outcome}', w, z);
      -- 6, second half: its own page prints the next round
      update pipeline.scholarship_pages sp set facts = jsonb_set(jsonb_set(sp.facts, '{dates,close}', jsonb_build_object('date', v_later, 'text', 'simulated next round', 'precision', 'day')), '{dates,open}', jsonb_build_object('date', current_date - 1, 'text', 'simulated next round', 'precision', 'day')) where sp.scholarship_id = x.id;
      r := security.scholarship_next_round_v1(array[x.id], 'simulation 117557B, rolled back', false);
      perform security.gdam_publish_v1(array[c.id], 'courses', 'scholarships');
      v_out := v_out || format('; next round %s (%s), website %s zoho %s', r #>> '{rows,0,outcome}', left(coalesce(r #>> '{rows,0,detail}', ''), 90),
        (select coalesce(string_agg(a->>'application_deadline', ','), 'none') from jsonb_array_elements(public.website_v3_course(c.stable_key) #> '{item,scholarships}') a where a->>'scholarship_id' = x.stable_key),
        (position(x.stable_key in public.zoho_v3_course(c.stable_key)::text) > 0 and position(v_later::text in public.zoho_v3_course(c.stable_key)::text) > 0));
      select max(id) into ev from pipeline.admin_control_events;
      r := security.scholarship_next_round_v1(array[x.id], 'simulation 117557B, rolled back', false);
      v_out := v_out || format('; again %s, receipts %s', r #>> '{rows,0,outcome}', (select count(*) from pipeline.admin_control_events e where e.id > ev and e.area = 'scholarships'));
      v_done := v_done + 1;
      raise exception 'undo' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;
  if clock_timestamp() > timestamptz '2000-01-01' then raise exception 'SIM sim117557B awards: % (% s)', v_out, round(extract(epoch from clock_timestamp() - t0)); end if;
  raise exception 'CF-DBTEST-PASSED sim117557B awards: % (% s)', v_out, round(extract(epoch from clock_timestamp() - t0));
end $t$;
