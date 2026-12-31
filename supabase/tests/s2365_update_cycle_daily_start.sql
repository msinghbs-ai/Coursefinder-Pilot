-- Guards: CF-247 s2365 UpdateCycle-DailyStart (UPDATE-CYCLE-V743.md section 7, line 9). Run after s2327, s2326 and its own migration, then rolled back. The university is picked at run time.
-- No site and no container is called: a request leaves the database only on commit; each answer is made inside the test.
--   (A) off unless both switches are on, nothing before its hour, no caller without the service role; (B) one start a day by itself, then steps, never a second start the same day; an entry that is no university is
--   recorded once and stops nobody; (C) the ended look's changed lines are handed over; a busy university keeps its lines for the next tick; (D) the report: open lines by name, then every course answered;
--   (E) the next day it starts by itself again.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_p uuid; j jsonb; v_run uuid; v_n integer; v_h integer := extract(hour from now() at time zone 'Australia/Melbourne')::integer; k record; v_say text; v_line bigint; v_one bigint;
begin
  -- (A)
  if has_function_privilege('authenticated', 'security.cycle_daily_tick_v1()', 'execute') or has_function_privilege('anon', 'security.cycle_run_report_v1(uuid)', 'execute') then raise exception '(A) a function is open'; end if;
  select g.provider_id into v_p from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active' and c.open_to_international join catalogue.providers p on p.id = g.provider_id and p.lifecycle_status = 'active'
    join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.captured_at < now() - interval '3 days' and e.storage_path is not null
   where g.status = 'bound' and g.url is not null and not exists (select 1 from pipeline.admit_now_units u where u.provider_id = g.provider_id and u.state in ('queued', 'running')) group by 1 having count(*) between 6 and 60 order by count(*), 1 limit 1;
  if v_p is null then raise exception 's2365 setup: no university with a few bound pages'; end if;
  update pipeline.platform_toolset_settings s set value = v.v from (values ('cycle.daily_universities', jsonb_build_array(v_p, 'not a university')), ('cycle.daily_hour', '0'::jsonb), ('cycle.pages_per_run', '5'::jsonb), ('cycle.daily_on', '1'::jsonb)) v(k, v) where s.toolset_key = 'pipeline' and s.key = v.k;
  update pipeline.platform_toolset_settings set value = '1' where toolset_key = 'pipeline' and key like 'cycle.days.%';
  if security.cycle_daily_tick_v1() <> '{"on": false}' then raise exception '(A) it runs while the update cycle is off'; end if;
  update pipeline.platform_toolset_settings set value = case key when 'cycle.update_on' then '1'::jsonb else '0'::jsonb end where toolset_key = 'pipeline' and key in ('cycle.update_on', 'cycle.daily_on');
  if security.cycle_daily_tick_v1() <> '{"on": false}' then raise exception '(A) it runs while the daily start is off'; end if;
  update pipeline.platform_toolset_settings set value = '1' where toolset_key = 'pipeline' and key = 'cycle.daily_on';
  if v_h < 23 then
    update pipeline.platform_toolset_settings set value = to_jsonb(v_h + 1) where toolset_key = 'pipeline' and key = 'cycle.daily_hour';
    j := security.cycle_daily_tick_v1();
    if exists (select 1 from pipeline.cycle_look_runs) then raise exception '(A) it starts before its hour: %', j; end if;
    update pipeline.platform_toolset_settings set value = '0' where toolset_key = 'pipeline' and key = 'cycle.daily_hour';
  end if;

  -- (B)
  j := security.cycle_daily_tick_v1();
  select id into v_run from pipeline.cycle_look_runs where provider_id = v_p;
  if v_run is null or not j @> jsonb_build_object('on', true, 'universities', jsonb_build_array(jsonb_build_object('university', v_p, 'look', jsonb_build_object('started', true, 'run', v_run)))) then raise exception '(B) not started: %', j; end if;
  if (select count(*) from pipeline.cycle_looks where run_id = v_run) not between 1 and 5 then raise exception '(B) not within the limit on Settings: %', j; end if;
  j := security.cycle_daily_tick_v1(); j := security.cycle_daily_tick_v1();
  if (select count(*) from pipeline.cycle_look_runs where provider_id = v_p) <> 1 or not exists (select 1 from jsonb_array_elements(j->'universities') u where u->>'university' = v_p::text and u->'look' ? 'moved') then raise exception '(B) a second start, or no step: %', j; end if;
  select count(*) into v_n from pipeline.admin_control_events where action = 'cycle_daily_fault' and target = 'not a university' and created_at >= now();
  if v_n <> 1 then raise exception '(B) the entry that is no university is recorded % times', v_n; end if;

  -- (C) every look answered: one changed, the others the same
  select l.look_id into v_one from pipeline.cycle_due_lines l where l.run_id = v_run and l.course_id is not null and l.field = 'fees' and l.look_id is not null order by l.look_id limit 1;
  if v_one is null then raise exception '(C) setup: no fee line'; end if;
  for k in select * from pipeline.cycle_looks where run_id = v_run and state <> 'done' loop perform security.cycle_look_settle_v1(k.id, case when k.id = v_one then 'NEW_COPY' else 'UNCHANGED' end, null); end loop;
  if (select look_outcome from pipeline.cycle_due_lines where look_id = v_one limit 1) is distinct from 'NEW_COPY' then raise exception '(C) setup: the look is %', (select outcome || coalesce(': ' || why, '') from pipeline.cycle_looks where id = v_one); end if;
  j := security.cycle_daily_tick_v1();
  if (select state from pipeline.cycle_look_runs where id = v_run) <> 'looked' then raise exception '(C) the look has not ended: %', j; end if;
  if exists (select 1 from pipeline.cycle_due_lines where run_id = v_run and look_outcome in ('NEW_COPY', 'NO_LOOK_NEEDED') and handed_at is null) then raise exception '(C) a changed line is not handed over: %', j; end if;
  if exists (select 1 from pipeline.cycle_due_lines where run_id = v_run and look_outcome = 'UNCHANGED' and handed_at is not null) then raise exception '(C) an unchanged line is handed over'; end if;
  if not exists (select 1 from pipeline.admit_now_units where provider_id = v_p and state in ('queued', 'running')) then raise exception '(C) nothing was started: %', j; end if;
  update pipeline.cycle_due_lines set handed_at = null where look_id = v_one and field = 'fees' returning id into v_line;  -- a line left over while the university is busy
  j := security.cycle_daily_tick_v1();
  if (select handed_at from pipeline.cycle_due_lines where id = v_line) is not null or not exists (select 1 from jsonb_array_elements(j->'universities') u where u->'handed'->>'why' = 'BUSY') then raise exception '(C) the busy university: %', j; end if;
  update pipeline.cycle_due_lines set handed_at = now() where id = v_line;

  -- (D)
  j := security.cycle_run_report_v1(v_run);
  if jsonb_array_length(j->'open') = 0 or (j->>'courses_answered')::integer >= (j->>'courses')::integer then raise exception '(D) nothing is open: %', j; end if;
  update pipeline.cycle_outcomes set outcome = 'SAME', decided_at = now() where run_id in (select update_run_id from pipeline.cycle_due_lines where run_id = v_run) and outcome is null;
  j := security.cycle_run_report_v1(v_run);
  if j->'open' <> '[]' or j->>'courses_answered' <> j->>'courses' or not j->'answers' ?& array['SAME', 'UNCHANGED'] then raise exception '(D) not every course has its answer: %', j; end if;
  v_say := format('%s courses, %s lines, answers %s', j->>'courses', j->>'lines', j->'answers');

  -- (E)
  update pipeline.cycle_look_runs set created_at = created_at - interval '1 day' where id = v_run;
  j := security.cycle_daily_tick_v1();
  if (select count(*) from pipeline.cycle_look_runs where provider_id = v_p and reason = (select reason from pipeline.cycle_look_runs where id = v_run)) <> 2 then raise exception '(E) no second start: %', j; end if;
  raise exception 'CF-DBTEST-PASSED s2365: off by either switch and before its hour; two starts by itself on two days; %; a wrong entry recorded once; a busy university keeps its line (% s)', v_say, round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
