-- CF-247 s2117 a chosen-course request writes only its chosen course and field (COORD (S2-COORD) release 100 §1, release 101 §1; S3-Build QA
-- 21 Dec 11:13 "P0 CHANGES"), rolled back. Part 1 of 3 (each part runs one cycle, so each stays inside the answer limit):
--   s2117  (this file): the chosen course, fees only; the replacement receipt; two status reads; the request side; Admit now adds out_of_scope.
--   s2117b: the whole-university control (five writes) and older-cycle attribution (row-linked only, also after polling).
--   s2117c: two requests joined on one run (A fees, B intakes) in both orders: the exact two writer pairs.
-- The shape is taken from the live store, none named: the smallest recent finished fields_v1 job whose signed fee readings cover five or more
-- bound courses of one university (no manual lock, no held golden page): the shape of the SAE request (one university, five courses read, one
-- chosen). In the transaction each of the five courses' live fees is made to differ from what its page signed, so the governed writer would
-- replace every one of them (s2117b proves it does, with no scope).
--   (1) write scope {"course_ids": [one], "fields": ["fees"]} on the cycle's run: the fee writer replaces the chosen course's fee only and its
--       receipt keeps the old row (before: the old fee id and amount); the other four are counted out_of_scope and their fee rows do not change;
--       the intake writer is not called (no intake row of the university changes; intakes out_of_scope = the courses with an intake reading); the
--       ledger holds the chosen course's rows only; the attribution view gives the cycle exactly its ledger rows and credits no other cycle with
--       them; two status reads (security.ondemand_run_fields_v1) are identical, not null, and name the chosen course only; a repeated admit
--       answers "already admitted" and changes no total.
--   (3) the request side: the write scope is checked (unknown key, a course of another university, a field other than fees or intakes are
--       refused; no scope is unlimited) and is a per-field allow-list; joins are field by field in both orders; all fees with B intakes allows
--       intakes for B only; an empty list denies; a field not named is not written; a whole-university join makes the run unlimited.
--   (4) Admit now adds out_of_scope across units.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare j uuid; p uuid; cs uuid[]; c1 uuid; nfee int; nint int; run uuid; cy uuid; a jsonb; y pipeline.mdg_cycles; ctry uuid; wnd int;
        t_read timestamptz; old_ids uuid[]; old_amount numeric[]; rep_ok boolean; rep_dbg text;
        led_courses uuid[]; led_n int; led_int int; oos_f int; oos_i int; others_before text; others_after text; ints_before text; ints_after text;
        view_n int; view_other int; again jsonb; dbg text; led_again int; w jsonb; ok boolean; st1 jsonb; st2 jsonb;
        route jsonb := '{"container": [{"field": "fees"}, {"field": "intakes"}]}';
begin
  select r.id into run from pipeline.university_runs r where not r.sandbox order by r.started_at desc limit 1;
  if run is null then raise exception 'test setup: no university run to carry the write scope'; end if;
  -- the shape (QA 11:13: the smallest shapes; locks and held golden pages read once, recent jobs first)
  for wnd in select unnest(array[3, 14, 60]) loop  -- fixed: fixture search windows in days, newest first
    select z.job_id, z.provider_id into j, p from (
      with lk as materialized (select l.entity_id c from pipeline.manual_locks l
                               union select f.course_id from pipeline.manual_locks l join catalogue.course_fees f on f.id = l.entity_id),
           gh as materialized (select distinct gp.provider_id from pipeline.module_golden_pages gp where gp.retired_at is null and gp.held)
      select r.job_id, min(c.provider_id::text)::uuid provider_id
        from pipeline.reader_job_item_results r
        join pipeline.reader_jobs jb on jb.id = r.job_id and jb.route = 'fields_v1' and jb.state = 'done' and jb.created_at > now() - make_interval(days => wnd)
        join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
        join catalogue.courses c on c.id = g.course_id
       where r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object' and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') is not null
         and c.id not in (select lk.c from lk where lk.c is not null) and c.provider_id not in (select gh.provider_id from gh)
       group by r.job_id having count(distinct g.course_id) >= 5 and count(distinct c.provider_id) = 1
       order by count(distinct g.course_id), max(r.recorded_at) desc limit 1) z;
    exit when j is not null;
  end loop;
  if j is null then raise exception 'test setup: no fields job with fee readings for five courses of one university'; end if;
  cs := array(select distinct g.course_id from pipeline.reader_job_item_results r
                join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
                join catalogue.courses c on c.id = g.course_id
               where r.job_id = j and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object' and upper(r.output->>'cricos') = upper(c.course_code)
                 and (r.output->'fee'->>'year') is not null
                 and not exists (select 1 from pipeline.manual_locks l where l.entity_id = c.id)
                 and not exists (select 1 from pipeline.manual_locks l join catalogue.course_fees f on f.id = l.entity_id where f.course_id = c.id)
               order by 1);
  if cardinality(cs) < 5 then raise exception 'test setup: the shape has % eligible courses, not five', cardinality(cs); end if;
  c1 := cs[1];
  select pr.country_id into ctry from catalogue.providers pr where pr.id = p;
  t_read := (select min(r.recorded_at) from pipeline.reader_job_item_results r where r.job_id = j);
  nfee := (select count(distinct g.course_id) from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
            where r.job_id = j and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object');
  nint := (select count(distinct g.course_id) from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
            where r.job_id = j and r.status = 'ok' and r.output->>'intake_status' = 'read');
  -- every eligible course has an existing, differing live value (QA 11:13: not cleared), written before the page was read
  update catalogue.course_fees x set amount = x.amount + 1, created_at = least(x.created_at, t_read - interval '1 day'), updated_at = least(x.updated_at, t_read - interval '1 day')
   where x.course_id = any (cs) and x.status = 'active';
  if (select count(distinct x.course_id) from catalogue.course_fees x where x.course_id = any (cs) and x.status = 'active') < 5 then
    raise exception 'test setup: fewer than five eligible courses have an existing fee to replace'; end if;
  select array_agg(x.id order by x.id), array_agg(x.amount order by x.id) into old_ids, old_amount
    from catalogue.course_fees x where x.course_id = c1 and x.status = 'active';
  if old_ids is null then raise exception 'test setup: the chosen course has no existing fee'; end if;

  -- (1) chosen course, fees only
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
  -- the one replacement's receipt keeps the old row: its before names one of the chosen course's old fee ids with its old amount
  rep_ok := exists (select 1 from pipeline.admin_control_events e
                     join pipeline.mdg_cycle_writes w on w.cycle_id = cy and w.domain = 'fees' and e.detail->>'row_id' = w.row_id::text
                     cross join lateral jsonb_array_elements(case when jsonb_typeof(e.detail->'before') = 'array' then e.detail->'before' else '[]'::jsonb end) b
                    where e.created_at >= now() and pg_input_is_valid(b->>'fee_id', 'uuid') and (b->>'fee_id')::uuid = any (old_ids)
                      and (b->>'amount')::numeric = old_amount[array_position(old_ids, (b->>'fee_id')::uuid)]);
  rep_dbg := (select left(string_agg(e.action || ':' || coalesce(e.detail->>'write', '') || ':' || coalesce(e.detail->>'row_id', '') || ':' || coalesce((e.detail->'before')::text, ''), ' | '), 900)
                from pipeline.admin_control_events e where e.created_at >= now() and e.area = 'fees');
  view_other := (select count(*) from pipeline.mdg_cycle_admitted_rows_v1 v
                  where v.cycle_id <> cy and v.row_id in (select w.row_id from pipeline.mdg_cycle_writes w where w.cycle_id = cy));
  st1 := security.ondemand_run_fields_v1(run, route);
  st2 := security.ondemand_run_fields_v1(run, route);
  again := security.mdg_cycle_admit_v1(cy);
  led_again := (select count(*) from pipeline.mdg_cycle_writes w where w.cycle_id = cy);
  if led_courses is distinct from array[c1] then raise exception '(1) the fee writer wrote other courses than the chosen one: % (chosen %) %', led_courses, c1, dbg; end if;
  if not coalesce(rep_ok, false) then raise exception '(1) the replacement has no receipt keeping the old value % %: %', old_ids, old_amount, rep_dbg; end if;
  if oos_f is distinct from nfee - 1 then raise exception '(1) fees out_of_scope is not the other courses with a reading: % (expected %)', oos_f, nfee - 1; end if;
  if others_before is distinct from others_after then raise exception '(1) another course''s fee rows changed'; end if;
  if led_int <> 0 or ints_before is distinct from ints_after then raise exception '(1) a fees-only request wrote an intake: % ledger rows', led_int; end if;
  if oos_i is distinct from nint then raise exception '(1) intakes out_of_scope is not the courses with an intake reading: % (expected %)', oos_i, nint; end if;
  if view_n <> led_n then raise exception '(1) the attribution view does not give the cycle exactly its ledger rows: % view, % ledger', view_n, led_n; end if;
  if view_other <> 0 then raise exception '(1) another cycle is credited with this cycle''s rows: %', view_other; end if;
  -- two status reads: identical, totals not null, receipts of the chosen course only, no intake
  if st1 is null or st1 is distinct from st2 then raise exception '(1) two status reads differ: % / %', left(st1::text, 400), left(st2::text, 400); end if;
  if st1->'fees'->>'admitted' is null or st1->'intakes'->>'admitted' is null then raise exception '(1) a status read has a null total: %', left(st1::text, 600); end if;
  if exists (select 1 from jsonb_array_elements(st1->'fees'->'receipts') r where r->>'course_id' is distinct from c1::text)
     or (st1->'fees'->>'admitted')::int > 1 then raise exception '(1) the status names another course than the chosen one: %', left(st1::text, 600); end if;
  if (st1->'intakes'->>'admitted')::int <> 0 or jsonb_array_length(st1->'intakes'->'receipts') <> 0 then raise exception '(1) the status shows an intake: %', left(st1::text, 600); end if;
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

  -- (4) Admit now adds out_of_scope
  if (security.admit_now_add_v1(security.admit_now_zero_v1(), '{"out_of_scope": 4}'::jsonb)->>'out_of_scope')::int <> 4 then raise exception '(4) out_of_scope is not added'; end if;

  raise exception 'CF-DBTEST-PASSED s2117 (shape: % eligible, % fee courses, % intake courses; chosen 1 written, % out_of_scope; status fees admitted %)',
    cardinality(cs), nfee, nint, oos_f, st1->'fees'->>'admitted';
end $t$;
