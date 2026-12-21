-- CF-247 s2117 part 3 of 3 (COORD (S2-COORD) release 100 §1, release 101 §1; S3-Build QA 21 Dec 11:13 "P0 CHANGES": "A fees + B intakes
-- also permits A intakes and B fees"), rolled back.
-- Two requests on one run: request 1 chose course A for fees, request 2 chose course B for intakes. The shape is taken from the live store, none
-- named: the smallest recent finished fields_v1 job with signed fee and intake readings for two or more bound courses of one university (no manual
-- lock, no held golden page). A and B are two of them; both their live fees are made to differ, so a fee writer that reached B would write it.
--   (6) the run's scope is the same whichever request joins first (each request's scope from security.ondemand_write_scope_v1, the second
--       joined with security.ondemand_run_write_scope_join_v1, in both orders): {"fees": [A], "intakes": [B]}.
--   (7) the cycle on that run calls the fee writer for A only and the intake writer for B only (the exact two writer pairs: claimed or held one
--       course each); the ledger holds A's fee and no other fee, and B's intakes and no other intake; B's fee rows and A's intake rows do not
--       change; every other course with a reading is out_of_scope; two status reads are identical, not null, and name A for fees and B for intakes.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare j uuid; p uuid; cs uuid[]; ca uuid; cb uuid; run uuid; cy uuid; a jsonb; y pipeline.mdg_cycles; ctry uuid; wnd int; t_read timestamptz;
        sa jsonb; sb jsonb; w1 jsonb; w2 jsonb; nfee int; nint int; st1 jsonb; st2 jsonb;
        led_f uuid[]; led_i uuid[]; bfee_before text; bfee_after text; aint_before text; aint_after text; fc int; ic int;
        route jsonb := '{"container": [{"field": "fees"}, {"field": "intakes"}]}';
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
       where r.status = 'ok' and upper(r.output->>'cricos') = upper(c.course_code)
         and jsonb_typeof(r.output->'fee') = 'object' and (r.output->'fee'->>'year') is not null and r.output->>'intake_status' = 'read'
         and c.id not in (select lk.c from lk where lk.c is not null) and c.provider_id not in (select gh.provider_id from gh)
       group by r.job_id having count(distinct g.course_id) >= 2 and count(distinct c.provider_id) = 1
       order by count(distinct g.course_id), max(r.recorded_at) desc limit 1) z;
    exit when j is not null;
  end loop;
  if j is null then raise exception 'test setup: no fields job with fee and intake readings for two courses of one university'; end if;
  cs := array(select distinct g.course_id from pipeline.reader_job_item_results r
                join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
                join catalogue.courses c on c.id = g.course_id
               where r.job_id = j and r.status = 'ok' and upper(r.output->>'cricos') = upper(c.course_code)
                 and jsonb_typeof(r.output->'fee') = 'object' and (r.output->'fee'->>'year') is not null and r.output->>'intake_status' = 'read'
                 and not exists (select 1 from pipeline.manual_locks l where l.entity_id = c.id)
                 and not exists (select 1 from pipeline.manual_locks l join catalogue.course_fees f on f.id = l.entity_id where f.course_id = c.id)
               order by 1);
  ca := cs[1]; cb := cs[2];
  select pr.country_id into ctry from catalogue.providers pr where pr.id = p;
  t_read := (select min(r.recorded_at) from pipeline.reader_job_item_results r where r.job_id = j);
  nfee := (select count(distinct g.course_id) from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
            where r.job_id = j and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object');
  nint := (select count(distinct g.course_id) from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
            where r.job_id = j and r.status = 'ok' and r.output->>'intake_status' = 'read');
  update catalogue.course_fees x set amount = x.amount + 1, created_at = least(x.created_at, t_read - interval '1 day'), updated_at = least(x.updated_at, t_read - interval '1 day')
   where x.course_id in (ca, cb) and x.status = 'active';

  -- (6) the joined scope, in both orders
  sa := security.ondemand_write_scope_v1(jsonb_build_object('write_scope', jsonb_build_object('course_ids', jsonb_build_array(ca), 'fields', jsonb_build_array('fees'))), array[p], p);
  sb := security.ondemand_write_scope_v1(jsonb_build_object('write_scope', jsonb_build_object('course_ids', jsonb_build_array(cb), 'fields', jsonb_build_array('intakes'))), array[p], p);
  w1 := security.ondemand_run_write_scope_join_v1(jsonb_build_object('ondemand', jsonb_build_object('write_scope', sa)), sb) -> 'ondemand' -> 'write_scope';
  w2 := security.ondemand_run_write_scope_join_v1(jsonb_build_object('ondemand', jsonb_build_object('write_scope', sb)), sa) -> 'ondemand' -> 'write_scope';
  if w1 is distinct from w2 then raise exception '(6) the joined scope depends on the order: % / %', w1, w2; end if;
  if w1 is distinct from jsonb_build_object('fees', jsonb_build_array(ca), 'intakes', jsonb_build_array(cb)) then
    raise exception '(6) the joined scope is not A fees and B intakes: %', w1; end if;

  -- (7) the cycle on the joined run
  bfee_before := (select string_agg(f.id::text || f.status || f.amount::text, ',' order by f.id) from catalogue.course_fees f where f.course_id <> ca and f.course_id in (select unnest(cs) union select cb));
  aint_before := (select string_agg(i.id::text || i.status || i.start_date::text, ',' order by i.id) from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id where c.provider_id = p and i.course_id <> cb);
  insert into pipeline.mdg_cycles (country_id, provider_ids, state, jobs, job_domains, report, requested_by, reason)
  values (ctry, array[p], 'reading', jsonb_build_array(j), jsonb_build_object(j::text, 'both'), '{}'::jsonb, 's2117 test', 's2117 test') returning id into cy;
  update pipeline.university_runs set stage_state = coalesce(stage_state, '{}'::jsonb) || jsonb_build_object('cycle', cy, 'ondemand', jsonb_build_object('write_scope', w1))
   where id = run;
  a := security.mdg_cycle_admit_v1(cy);
  select * into y from pipeline.mdg_cycles where id = cy;
  led_f := array(select distinct w.course_id from pipeline.mdg_cycle_writes w where w.cycle_id = cy and w.domain = 'fees');
  led_i := array(select distinct w.course_id from pipeline.mdg_cycle_writes w where w.cycle_id = cy and w.domain = 'intakes');
  bfee_after := (select string_agg(f.id::text || f.status || f.amount::text, ',' order by f.id) from catalogue.course_fees f where f.course_id <> ca and f.course_id in (select unnest(cs) union select cb));
  aint_after := (select string_agg(i.id::text || i.status || i.start_date::text, ',' order by i.id) from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id where c.provider_id = p and i.course_id <> cb);
  fc := (select sum(coalesce((e->>'claimed')::int, 0) + coalesce((e->>'held')::int, 0)) from jsonb_array_elements(y.report->'fees') e where e->>'job' = j::text);
  ic := (select sum(coalesce((e->>'claimed')::int, 0) + coalesce((e->>'held')::int, 0)) from jsonb_array_elements(y.report->'intakes') e where e->>'job' = j::text);
  st1 := security.ondemand_run_fields_v1(run, route);
  st2 := security.ondemand_run_fields_v1(run, route);
  if fc is distinct from 1 or ic is distinct from 1 then
    raise exception '(7) the writers were not called for exactly one course each: fees %, intakes % (%)', fc, ic, left(jsonb_build_object('fees', y.report->'fees', 'intakes', y.report->'intakes')::text, 700); end if;
  if led_f is distinct from array[ca] then raise exception '(7) the fee writer did not write A only: % (A %)', led_f, ca; end if;
  if not (led_i <@ array[cb]) then raise exception '(7) the intake writer wrote another course than B: % (B %)', led_i, cb; end if;
  if bfee_before is distinct from bfee_after then raise exception '(7) a fee of a course other than A changed'; end if;
  if aint_before is distinct from aint_after then raise exception '(7) an intake of a course other than B changed'; end if;
  if (y.report->'out_of_scope'->>'fees')::int is distinct from nfee - 1 or (y.report->'out_of_scope'->>'intakes')::int is distinct from nint - 1 then
    raise exception '(7) out_of_scope is not every other course with a reading: % (expected fees %, intakes %)', y.report->'out_of_scope', nfee - 1, nint - 1; end if;
  if st1 is null or st1 is distinct from st2 or st1->'fees'->>'admitted' is null or st1->'intakes'->>'admitted' is null then
    raise exception '(7) two status reads differ or carry a null total: % / %', left(st1::text, 400), left(st2::text, 400); end if;
  if exists (select 1 from jsonb_array_elements(st1->'fees'->'receipts') r where r->>'course_id' is distinct from ca::text)
     or exists (select 1 from jsonb_array_elements(st1->'intakes'->'receipts') r where r->>'course_id' is distinct from cb::text) then
    raise exception '(7) the status names an opposite pair: %', left(st1::text, 600); end if;

  raise exception 'CF-DBTEST-PASSED s2117c (shape: % fee courses, % intake courses; fees written for A, intakes written for B: % row(s))', nfee, nint, cardinality(led_i);
end $t$;
