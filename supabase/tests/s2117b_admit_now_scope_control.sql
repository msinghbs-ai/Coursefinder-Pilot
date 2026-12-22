-- CF-247 s2117 part 2 of 3 (COORD (S2-COORD) release 100 §1, release 101 §1; S3-Build QA 21 Dec 11:13 "P0 CHANGES"), rolled back.
--   (2) control, whole university (no write scope): the same five-course shape as s2117 (smallest recent finished fields_v1 job whose signed fee
--       readings cover five or more bound courses of one university; each course's live fee made to differ) writes all five, with no scope and
--       nothing out_of_scope, as before; the attribution view gives the cycle exactly its ledger rows; two status reads are identical and not null.
--   (5) attribution of an older cycle (no ledger), QA 11:13: credited only through a row-linked writer record.
--       - intakes: one old and one new active intake on the same evidence the older cycle's job read; only the new one carries the cycle's
--         autoswitch receipt. Only the new one is credited, on the first read and again after polling (a second read and two status reads).
--       - fees: a fee row whose notes name the cycle's job and whose time falls in the cycle's window is credited; a fee row on the same
--         evidence that names no job of the cycle is not.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare j uuid; p uuid; cs uuid[]; run uuid; cy uuid; a jsonb; y pipeline.mdg_cycles; ctry uuid; wnd int; t_read timestamptz;
        wset uuid[]; whole_oos int; whole_scope jsonb; whole_led int; whole_view int; st1 jsonb; st2 jsonb;
        route jsonb := '{"container": [{"field": "fees"}, {"field": "intakes"}]}';
        oj uuid; oev uuid; op uuid; ocy uuid; i_old uuid; i_new uuid; f_linked uuid; f_other uuid; ev_id bigint; att bigint;
        cred1 uuid[]; cred2 uuid[]; fcred uuid[]; s1 jsonb; s2 jsonb;
begin
  select r.id into run from pipeline.university_runs r where not r.sandbox order by r.started_at desc limit 1;
  if run is null then raise exception 'test setup: no university run'; end if;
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
  select pr.country_id into ctry from catalogue.providers pr where pr.id = p;
  t_read := (select min(r.recorded_at) from pipeline.reader_job_item_results r where r.job_id = j);
  update catalogue.course_fees x set amount = x.amount + 1, created_at = least(x.created_at, t_read - interval '1 day'), updated_at = least(x.updated_at, t_read - interval '1 day')
   where x.course_id = any (cs) and x.status = 'active';

  -- (2) control: whole university, no write scope
  insert into pipeline.mdg_cycles (country_id, provider_ids, state, jobs, job_domains, report, requested_by, reason)
  values (ctry, array[p], 'reading', jsonb_build_array(j), jsonb_build_object(j::text, 'both'), '{}'::jsonb, 's2117 test', 's2117 test') returning id into cy;
  update pipeline.university_runs set stage_state = (coalesce(stage_state, '{}'::jsonb) #- '{ondemand,write_scope}') || jsonb_build_object('cycle', cy) where id = run;
  a := security.mdg_cycle_admit_v1(cy);
  select * into y from pipeline.mdg_cycles where id = cy;
  wset := array(select distinct w.course_id from pipeline.mdg_cycle_writes w where w.cycle_id = cy and w.domain = 'fees' and w.course_id = any (cs) order by 1);
  whole_oos := (y.report->'out_of_scope'->>'fees')::int; whole_scope := y.report->'write_scope';
  whole_led := (select count(*) from pipeline.mdg_cycle_writes w where w.cycle_id = cy);
  whole_view := (select count(*) from pipeline.mdg_cycle_admitted_rows_v1 v where v.cycle_id = cy);
  st1 := security.ondemand_run_fields_v1(run, route);
  st2 := security.ondemand_run_fields_v1(run, route);
  if cardinality(wset) is distinct from cardinality(cs) or cardinality(cs) < 5 then
    raise exception '(2) a whole-university admit did not write every eligible course: % of % (%)', cardinality(wset), cardinality(cs), left(jsonb_build_object('fees', a->'fees', 'stop', a->'stop')::text, 600); end if;
  if whole_view <> whole_led then raise exception '(2) the attribution view does not give the control exactly its ledger rows: % view, % ledger', whole_view, whole_led; end if;
  if whole_oos is distinct from 0 or whole_scope is distinct from 'null'::jsonb then raise exception '(2) a whole-university admit reported a scope: % %', whole_oos, whole_scope; end if;
  if st1 is null or st1 is distinct from st2 or st1->'fees'->>'admitted' is null then
    raise exception '(2) two status reads differ or carry a null total: % / %', left(st1::text, 400), left(st2::text, 400); end if;

  -- (5) older cycle: the smallest recent evidence a finished fields job read that holds two or more active intakes
  for wnd in select unnest(array[3, 14, 60]) loop  -- fixed: fixture search windows in days, newest first
    select i.job_id, i.evidence_id into oj, oev
      from pipeline.reader_jobs jb join pipeline.reader_job_items i on i.job_id = jb.id and i.status = 'ok' and i.receipt = 'result'
      join catalogue.course_intakes ci on ci.evidence_id = i.evidence_id and ci.status = 'active'
      join catalogue.courses c on c.id = ci.course_id
     where jb.route = 'fields_v1' and jb.state = 'done' and jb.created_at > now() - make_interval(days => wnd)
       -- the fee rows planted below are on an unlocked university with no held golden page (the write fence holds those)
       and not exists (select 1 from pipeline.module_golden_pages gp where gp.provider_id = c.provider_id and gp.retired_at is null and gp.held)
       and not exists (select 1 from pipeline.manual_locks l where l.entity_id = c.id)
       and not exists (select 1 from pipeline.manual_locks l join catalogue.course_fees f on f.id = l.entity_id where f.evidence_id = i.evidence_id)
     group by 1, 2 having count(*) >= 2 order by count(*), 1, 2 limit 1;
    exit when oj is not null;
  end loop;
  if oj is null then raise exception 'test setup: no read evidence with two active intakes'; end if;
  select array_agg(ci.id order by ci.id) into cred1 from catalogue.course_intakes ci where ci.evidence_id = oev and ci.status = 'active';
  i_old := cred1[1]; i_new := cred1[2];
  select c.provider_id into op from catalogue.course_intakes ci join catalogue.courses c on c.id = ci.course_id where ci.id = i_new;
  select pr.country_id into ctry from catalogue.providers pr where pr.id = op;
  insert into pipeline.mdg_cycles (country_id, provider_ids, state, jobs, job_domains, report, requested_by, reason, started_at, admitted_at)
  values (ctry, array[op], 'admitted', jsonb_build_array(oj), jsonb_build_object(oj::text, 'both'),
          jsonb_build_object('fees', jsonb_build_array(jsonb_build_object('job', oj, 'counts', jsonb_build_object('admitted', 1))),
                             'intakes', jsonb_build_array(jsonb_build_object('job', oj, 'counts', jsonb_build_object('admitted', 1)))),
          's2117 test', 's2117 test', now() - interval '2 hours', now() - interval '1 hour') returning id into ocy;
  -- the new intake's row-linked writer receipt (the old one has none)
  att := (select max(x.id) from pipeline.mapping_autoswitch_attempts x);
  if att is null then raise exception 'test setup: no autoswitch attempt to carry the planted receipt'; end if;
  insert into pipeline.admin_control_events (area, action, detail) values ('s2117 test', 's2117_test_receipt', jsonb_build_object('row_id', i_new)) returning id into ev_id;
  insert into pipeline.mapping_autoswitch_cycle_receipts (attempt_id, workflow_id, native_cycle_id, native_job_id, row_id, receipt_id)
  values (att, run, ocy, oj, i_new, ev_id);
  -- fees: one row naming the cycle's job in its window, one on the same evidence naming no job of the cycle
  select f.id into f_linked from catalogue.course_fees f where f.evidence_id = oev and f.status = 'active' order by f.id limit 1;
  select f.id into f_other from catalogue.course_fees f where f.evidence_id = oev and f.status = 'active' and f.id <> f_linked order by f.id limit 1;
  if f_linked is not null then
    update catalogue.course_fees x set notes = 'reader container job ' || oj::text || ' (s2117 test): planted', last_verified_at = now() - interval '90 minutes' where x.id = f_linked;
  end if;
  if f_other is not null then
    update catalogue.course_fees x set notes = 's2117 test: no job named', last_verified_at = now() - interval '90 minutes' where x.id = f_other;
  end if;
  update pipeline.university_runs set stage_state = coalesce(stage_state, '{}'::jsonb) || jsonb_build_object('cycle', ocy) where id = run;
  cred1 := array(select v.row_id from pipeline.mdg_cycle_admitted_rows_v1 v where v.cycle_id = ocy and v.domain = 'intakes' order by 1);
  s1 := security.ondemand_run_fields_v1(run, route);
  s2 := security.ondemand_run_fields_v1(run, route);
  cred2 := array(select v.row_id from pipeline.mdg_cycle_admitted_rows_v1 v where v.cycle_id = ocy and v.domain = 'intakes' order by 1);
  fcred := array(select v.row_id from pipeline.mdg_cycle_admitted_rows_v1 v where v.cycle_id = ocy and v.domain = 'fees' order by 1);
  if cred1 is distinct from array[i_new] then raise exception '(5) an older cycle was not credited with exactly its receipted intake: % (new %, old %)', cred1, i_new, i_old; end if;
  if cred2 is distinct from cred1 then raise exception '(5) polling changed the older cycle''s intake credit: % then %', cred1, cred2; end if;
  if s1 is null or s1 is distinct from s2 then raise exception '(5) two status reads of the older cycle differ: % / %', left(s1::text, 400), left(s2::text, 400); end if;
  if exists (select 1 from jsonb_array_elements(s1->'intakes'->'receipts') r where r->>'receipt_id' = 'intakes:' || i_old::text) then
    raise exception '(5) the status credits the old intake: %', left(s1::text, 600); end if;
  if f_other is not null and f_other = any (fcred) then raise exception '(5) an older cycle was credited with a fee row that names none of its jobs'; end if;
  if f_linked is not null and not f_linked = any (fcred) then raise exception '(5) an older cycle lost its row-linked fee write'; end if;

  raise exception 'CF-DBTEST-PASSED s2117b (control: % of % eligible written, % ledger rows; older cycle: intake credit %, fee credit %)',
    cardinality(wset), cardinality(cs), whole_led, cardinality(cred1), cardinality(fcred);
end $t$;
