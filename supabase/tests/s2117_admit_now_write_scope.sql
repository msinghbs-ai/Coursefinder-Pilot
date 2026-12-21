-- CF-247 s2117 a chosen-course request writes only its chosen courses and fields; a cycle's writes are attributed by its ledger (COORD (S2-COORD)
-- release 100 §1, release 101 §1; S3-Build QA 21 Dec 10:28), rolled back.
-- The shape is taken from the live store, none named: the smallest recent finished fields_v1 jobs whose signed fee readings cover five or more bound courses
-- (no manual lock, no held golden page) of one university (the shape of the SAE request: one university, several courses read, one chosen). In the
-- transaction each course's live fee is made to differ from what its page signed, so the governed writer replaces it; a test cycle reads that job.
--   (1) chosen course, fees only (write scope {"course_ids": [one], "fields": ["fees"]} on the cycle's run): the fee writer writes the chosen
--       course only; every other course with a reading is counted out_of_scope; no other course's fee rows change; the intake writer is not
--       called (no intake row of the university changes, intakes out_of_scope = the courses with an intake reading); the ledger holds the
--       chosen course's rows only; the attribution view gives the cycle exactly its ledger rows and credits no other cycle with them;
--       a repeated admit answers "already admitted" and changes no total. Then rolled back inside the test.
--   (2) control, whole university (no write scope), run first and rolled back: the same cycle shape writes every course the writer admits
--       (two or more; the chosen course of (1) is one of them), with no scope and nothing out_of_scope, as before.
--   (3) the request side: the write scope is checked (unknown key, a course of another university, a field other than fees or intakes are refused;
--       no scope is unlimited) and is a per-field allow-list; joins are field by field: A fees with B intakes, in both orders, allows A fees and
--       B intakes only; all fees with B intakes allows intakes for B only; an empty list denies; a whole-university join makes the run unlimited.
--   (4) Admit now adds out_of_scope across units.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare j uuid; p uuid; cs uuid[]; c1 uuid; nfee int; nint int; run uuid; cy uuid; a jsonb; y pipeline.mdg_cycles; ctry uuid; cand record; wset uuid[];
        whole_oos int; whole_scope jsonb; tried int := 0; t_read timestamptz; old_amount numeric[]; rep_ok boolean; whole_view int; whole_led int;
        led_courses uuid[]; led_n int; led_int int; oos_f int; oos_i int; others_before text; others_after text; ints_before text; ints_after text;
        view_n int; view_other int; again jsonb; dbg text; led_again int; whole_courses int; w jsonb; ok boolean;
begin
  select r.id into run from pipeline.university_runs r where not r.sandbox order by r.started_at desc limit 1;
  if run is null then raise exception 'test setup: no university run to carry the write scope'; end if;
  -- the shape: the smallest recent jobs with fee readings for three or more unlocked courses of one university; the first where the whole-university
  -- writer (the control, (2)) admits two or more courses once their active fees are set aside
  for cand in
    select r.job_id, min(c.provider_id::text)::uuid provider_id
      from pipeline.reader_job_item_results r join pipeline.reader_jobs jb on jb.id = r.job_id and jb.route = 'fields_v1' and jb.state = 'done'
      join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
      join catalogue.courses c on c.id = g.course_id
     where r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object' and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') is not null
       and not exists (select 1 from pipeline.manual_locks l where l.entity_id = c.id or l.entity_id in (select f.id from catalogue.course_fees f where f.course_id = c.id))
       and not exists (select 1 from pipeline.module_golden_pages gp where gp.provider_id = c.provider_id and gp.retired_at is null and gp.held)
     group by r.job_id having count(distinct g.course_id) >= 5 and count(distinct c.provider_id) = 1
     order by count(distinct g.course_id), max(r.recorded_at) desc limit 2  -- fixed: the smallest shapes, so the test stays inside the answer limit
  loop
    tried := tried + 1;
    j := cand.job_id; p := cand.provider_id;
    cs := array(select distinct g.course_id from pipeline.reader_job_item_results r
                  join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
                  join catalogue.courses c on c.id = g.course_id
                 where r.job_id = j and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object' and upper(r.output->>'cricos') = upper(c.course_code)
                   and (r.output->'fee'->>'year') is not null and not exists (select 1 from pipeline.manual_locks l where l.entity_id = c.id or l.entity_id in (select f.id from catalogue.course_fees f where f.course_id = c.id)) and not exists (select 1 from pipeline.module_golden_pages gp where gp.provider_id = c.provider_id and gp.retired_at is null and gp.held) order by 1);
    select pr.country_id into ctry from catalogue.providers pr where pr.id = p;
    t_read := (select min(r.recorded_at) from pipeline.reader_job_item_results r where r.job_id = j);
    -- (2) control first, rolled back: whole university, no write scope: every course the writer admits is written, as before
    begin
      -- each course's live fee differs from what the page signed, and was written before the page was read (so the reading is not older)
      update catalogue.course_fees x set amount = x.amount + 1, created_at = least(x.created_at, t_read - interval '1 day'), updated_at = least(x.updated_at, t_read - interval '1 day')
       where x.course_id = any (cs) and x.status = 'active';
      insert into pipeline.mdg_cycles (country_id, provider_ids, state, jobs, job_domains, report, requested_by, reason)
      values (ctry, array[p], 'reading', jsonb_build_array(j), jsonb_build_object(j::text, 'both'), '{}'::jsonb, 's2117 test', 's2117 test') returning id into cy;
      update pipeline.university_runs set stage_state = (coalesce(stage_state, '{}'::jsonb) #- '{ondemand,write_scope}') || jsonb_build_object('cycle', cy) where id = run;
      a := security.mdg_cycle_admit_v1(cy);
      select * into y from pipeline.mdg_cycles where id = cy;
      wset := array(select distinct w.course_id from pipeline.mdg_cycle_writes w where w.cycle_id = cy and w.domain = 'fees' and w.course_id = any (cs) order by 1);
      whole_oos := (y.report->'out_of_scope'->>'fees')::int; whole_scope := y.report->'write_scope';
      whole_led := (select count(*) from pipeline.mdg_cycle_writes w where w.cycle_id = cy);
      whole_view := (select count(*) from pipeline.mdg_cycle_admitted_rows_v1 v where v.cycle_id = cy);
      raise exception 's2117-undo';
    exception when others then
      if sqlerrm <> 's2117-undo' then raise exception '(2) the whole-university admit failed: %', sqlerrm; end if;
    end;
    exit when cardinality(wset) >= 5;
  end loop;
  if j is null then raise exception 'test setup: no fields job with fee readings for three courses of one university'; end if;
  whole_courses := cardinality(wset);
  if coalesce(whole_courses, 0) < 5 then raise exception '(2) a whole-university admit did not write five courses: % (jobs tried %)', wset, tried; end if;
  if whole_view <> whole_led then raise exception '(2) the attribution view does not give the control exactly its ledger rows: % view, % ledger', whole_view, whole_led; end if;
  if whole_oos is distinct from 0 or whole_scope is distinct from 'null'::jsonb then raise exception '(2) a whole-university admit reported a scope: % %', whole_oos, whole_scope; end if;
  c1 := wset[1];
  nfee := (select count(distinct g.course_id) from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
            where r.job_id = j and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object');
  nint := (select count(distinct g.course_id) from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
            where r.job_id = j and r.status = 'ok' and r.output->>'intake_status' = 'read');
  -- every course of the shape has a differing live value to replace
  update catalogue.course_fees x set amount = x.amount + 1, created_at = least(x.created_at, t_read - interval '1 day'), updated_at = least(x.updated_at, t_read - interval '1 day')
   where x.course_id = any (cs) and x.status = 'active';
  old_amount := array(select x.amount from catalogue.course_fees x where x.course_id = c1 and x.status = 'active' order by x.id);

  -- (1) chosen course, fees only; rolled back inside the test after its results are taken
  begin
    others_before := (select string_agg(f.id::text || f.status || f.amount::text, ',' order by f.id) from catalogue.course_fees f where f.course_id = any (cs) and f.course_id <> c1);
    ints_before := (select string_agg(i.id::text || i.status || i.start_date::text, ',' order by i.id) from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id where c.provider_id = p);
    insert into pipeline.mdg_cycles (country_id, provider_ids, state, jobs, job_domains, report, requested_by, reason)
    values (ctry, array[p], 'reading', jsonb_build_array(j), jsonb_build_object(j::text, 'both'), '{}'::jsonb, 's2117 test', 's2117 test') returning id into cy;
    update pipeline.university_runs set stage_state = coalesce(stage_state, '{}'::jsonb)
           || jsonb_build_object('cycle', cy, 'ondemand', jsonb_build_object('write_scope', security.ondemand_write_scope_v1(
              jsonb_build_object('write_scope', jsonb_build_object('course_ids', jsonb_build_array(c1), 'fields', jsonb_build_array('fees'))), array[p], p)))
     where id = run;
    a := security.mdg_cycle_admit_v1(cy);
    select * into y from pipeline.mdg_cycles where id = cy;
    dbg := left(jsonb_build_object('fees', a->'fees', 'stop', a->'stop')::text, 900);
    led_courses := array(select distinct w.course_id from pipeline.mdg_cycle_writes w where w.cycle_id = cy and w.domain = 'fees');
    led_n := (select count(*) from pipeline.mdg_cycle_writes w where w.cycle_id = cy);
    led_int := (select count(*) from pipeline.mdg_cycle_writes w where w.cycle_id = cy and w.domain = 'intakes');
    oos_f := (y.report->'out_of_scope'->>'fees')::int; oos_i := (y.report->'out_of_scope'->>'intakes')::int;
    others_after := (select string_agg(f.id::text || f.status || f.amount::text, ',' order by f.id) from catalogue.course_fees f where f.course_id = any (cs) and f.course_id <> c1);
    ints_after := (select string_agg(i.id::text || i.status || i.start_date::text, ',' order by i.id) from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id where c.provider_id = p);
    view_n := (select count(*) from pipeline.mdg_cycle_admitted_rows_v1 v where v.cycle_id = cy);
    -- the one replacement keeps the old value in its receipt (fee_slot_replace)
    rep_ok := exists (select 1 from pipeline.admin_control_events e join pipeline.mdg_cycle_writes w on w.cycle_id = cy and w.domain = 'fees' and e.detail->>'row_id' = w.row_id::text
                       where e.action = 'fee_slot_replace'
                         and exists (select 1 from unnest(old_amount) oa where jsonb_path_exists(e.detail, '$.**.amount ? (@ == $a)', jsonb_build_object('a', oa))));
    view_other := (select count(*) from pipeline.mdg_cycle_admitted_rows_v1 v
                    where v.cycle_id <> cy and v.row_id in (select w.row_id from pipeline.mdg_cycle_writes w where w.cycle_id = cy));
    again := security.mdg_cycle_admit_v1(cy);
    led_again := (select count(*) from pipeline.mdg_cycle_writes w where w.cycle_id = cy);
    raise exception 's2117-undo';
  exception when others then
    if sqlerrm <> 's2117-undo' then raise exception '(1) the chosen-course admit failed: %', sqlerrm; end if;
  end;
  if not coalesce(rep_ok, false) then raise exception '(1) the replacement has no receipt keeping the old value %', old_amount; end if;
  if led_courses is distinct from array[c1] then raise exception '(1) the fee writer wrote other courses than the chosen one: % (chosen %) %', led_courses, c1, dbg; end if;
  if oos_f is distinct from nfee - 1 then raise exception '(1) fees out_of_scope is not the other courses with a reading: % (expected %)', oos_f, nfee - 1; end if;
  if others_before is distinct from others_after then raise exception '(1) another course''s fee rows changed'; end if;
  if led_int <> 0 or ints_before is distinct from ints_after then raise exception '(1) a fees-only request wrote an intake: % ledger rows', led_int; end if;
  if oos_i is distinct from nint then raise exception '(1) intakes out_of_scope is not the courses with an intake reading: % (expected %)', oos_i, nint; end if;
  if view_n <> led_n then raise exception '(1) the attribution view does not give the cycle exactly its ledger rows: % view, % ledger', view_n, led_n; end if;
  if view_other <> 0 then raise exception '(1) another cycle is credited with this cycle''s rows: %', view_other; end if;
  if again->>'note' is distinct from 'already admitted' or led_again <> led_n then raise exception '(1) a repeated admit changed the totals: % % %', again, led_again, led_n; end if;

  -- (3) the request side
  begin perform security.ondemand_write_scope_v1(jsonb_build_object('write_scope', jsonb_build_object('courses', jsonb_build_array(c1))), array[p]); ok := false;
  exception when others then ok := sqlerrm like 'INVALID_INPUT%'; end;
  if not ok then raise exception '(3) an unknown write_scope key was accepted'; end if;
  begin perform security.ondemand_write_scope_v1(jsonb_build_object('write_scope', jsonb_build_object('course_ids', jsonb_build_array(c1))), array[gen_random_uuid()]); ok := false;
  exception when others then ok := sqlerrm like 'INVALID_INPUT%'; end;
  if not ok then raise exception '(3) a course of another university was accepted'; end if;
  begin perform security.ondemand_write_scope_v1(jsonb_build_object('write_scope', jsonb_build_object('fields', jsonb_build_array('links'))), array[p]); ok := false;
  exception when others then ok := sqlerrm like 'INVALID_INPUT%'; end;
  if not ok then raise exception '(3) a field other than fees or intakes was accepted'; end if;
  if security.ondemand_write_scope_v1(jsonb_build_object('provider_ids', jsonb_build_array(p)), array[p]) is not null then raise exception '(3) no write scope is not unlimited'; end if;
  w := security.ondemand_write_scope_v1(jsonb_build_object('write_scope', jsonb_build_object('course_ids', jsonb_build_array(c1, cs[2]), 'fields', jsonb_build_array('fees'))), array[p], gen_random_uuid());
  if w is distinct from jsonb_build_object('fees', '[]'::jsonb) then raise exception '(3) the scope was not cut to one university: %', w; end if;
  w := security.ondemand_write_scope_v1(jsonb_build_object('write_scope', jsonb_build_object('fields', jsonb_build_array('fees'))), array[p], p);
  if w is distinct from jsonb_build_object('fees', 'all') then raise exception '(3) a whole-university fees-only scope is not fees for all courses: %', w; end if;
  -- joins are field by field (QA 11:13): A fees joined with B intakes, in both orders, gives A fees and B intakes only
  for ok in select unnest(array[true, false]) loop
    w := security.ondemand_run_write_scope_join_v1(
           jsonb_build_object('ondemand', jsonb_build_object('write_scope', case when ok then jsonb_build_object('fees', jsonb_build_array(c1)) else jsonb_build_object('intakes', jsonb_build_array(cs[2])) end)),
           case when ok then jsonb_build_object('intakes', jsonb_build_array(cs[2])) else jsonb_build_object('fees', jsonb_build_array(c1)) end);
    if security.ondemand_write_scope_courses_v1(w->'ondemand'->'write_scope', 'fees') is distinct from array[c1]
       or security.ondemand_write_scope_courses_v1(w->'ondemand'->'write_scope', 'intakes') is distinct from array[cs[2]] then
      raise exception '(3) a join broadened across fields: %', w; end if;
  end loop;
  -- all fees joined with B intakes: fees for every course, intakes for B only
  w := security.ondemand_run_write_scope_join_v1(jsonb_build_object('ondemand', jsonb_build_object('write_scope', jsonb_build_object('fees', 'all'))),
         jsonb_build_object('intakes', jsonb_build_array(cs[2])));
  if security.ondemand_write_scope_courses_v1(w->'ondemand'->'write_scope', 'fees') is not null
     or security.ondemand_write_scope_courses_v1(w->'ondemand'->'write_scope', 'intakes') is distinct from array[cs[2]] then
    raise exception '(3) all fees with B intakes gave intakes beyond B: %', w; end if;
  -- an empty list denies; a field not named is not written; no scope is unlimited
  if security.ondemand_write_scope_courses_v1(jsonb_build_object('fees', '[]'::jsonb), 'fees') <> '{}'::uuid[]
     or security.ondemand_write_scope_allows_v1(jsonb_build_object('fees', 'all'), 'intakes')
     or not security.ondemand_write_scope_allows_v1(null, 'intakes') or security.ondemand_write_scope_courses_v1(null, 'fees') is not null then
    raise exception '(3) an empty list, an unnamed field or no scope is not read as written'; end if;
  w := security.ondemand_run_write_scope_join_v1(jsonb_build_object('ondemand', jsonb_build_object('write_scope', jsonb_build_object('fees', jsonb_build_array(c1)))), null);
  if w->'ondemand' ? 'write_scope' then raise exception '(3) a whole-university join did not make the run unlimited: %', w; end if;
  w := security.ondemand_run_write_scope_join_v1(jsonb_build_object('ondemand', jsonb_build_object('request', 'x')), jsonb_build_object('fees', jsonb_build_array(c1)));
  if w->'ondemand' ? 'write_scope' then raise exception '(3) joining an unlimited run limited it: %', w; end if;

  -- (5) an older cycle (no ledger) is credited only through row-linked writes: a fee row naming its job, written in its window; never an intake
  --     row on shared evidence without its own receipt
  insert into pipeline.mdg_cycles (country_id, provider_ids, state, jobs, job_domains, report, requested_by, reason, started_at, admitted_at)
  values (ctry, array[p], 'admitted', jsonb_build_array(j), jsonb_build_object(j::text, 'both'),
          jsonb_build_object('fees', jsonb_build_array(jsonb_build_object('job', j, 'counts', jsonb_build_object('admitted', 1))),
                             'intakes', jsonb_build_array(jsonb_build_object('job', j, 'counts', jsonb_build_object('admitted', 1)))),
          's2117 test', 's2117 test', now() - interval '2 hours', now() - interval '1 hour') returning id into cy;
  update catalogue.course_fees x set notes = 'reader container job ' || j::text || ' (s2117 test): planted', last_verified_at = now() - interval '90 minutes'
   where x.id = (select f.id from catalogue.course_fees f join pipeline.reader_job_items i on i.evidence_id = f.evidence_id and i.job_id = j and i.status = 'ok' and i.receipt = 'result'
                  where f.status = 'active' order by f.id limit 1);
  if (select count(*) from pipeline.mdg_cycle_admitted_rows_v1 v where v.cycle_id = cy and v.domain = 'intakes') <> 0 then
    raise exception '(5) an older cycle was credited with intake rows on shared evidence'; end if;
  if (select count(*) from pipeline.mdg_cycle_admitted_rows_v1 v join catalogue.course_fees f on f.id = v.row_id
       where v.cycle_id = cy and v.domain = 'fees' and f.notes not like 'reader container job ' || j::text || ' %') <> 0 then
    raise exception '(5) an older cycle was credited with a fee row that does not name its job'; end if;
  if (select count(*) from pipeline.mdg_cycle_admitted_rows_v1 v where v.cycle_id = cy and v.domain = 'fees') < 1
     and exists (select 1 from catalogue.course_fees f where f.notes like 'reader container job ' || j::text || ' (s2117 test)%' and f.status = 'active') then
    raise exception '(5) an older cycle lost its row-linked fee write'; end if;

  -- (4) Admit now adds out_of_scope
  if (security.admit_now_add_v1(security.admit_now_zero_v1(), '{"out_of_scope": 4}'::jsonb)->>'out_of_scope')::int <> 4 then raise exception '(4) out_of_scope is not added'; end if;

  raise exception 'CF-DBTEST-PASSED s2117 (job shape: % fee courses, % intake courses; chosen 1; whole %)', nfee, nint, whole_courses;
end $t$;
