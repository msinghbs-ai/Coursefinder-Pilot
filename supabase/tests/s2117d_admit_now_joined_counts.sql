-- CF-247 s2117 part 4 (S3-Build QA HOLD 21 Dec 14:47, "Joined counts"), rolled back. Two Admit now units on one run, both for fees: unit A
-- chose course A, unit B chose course B. The shape is s2117c's (the smallest recent finished fields_v1 job with signed fee and intake readings
-- for two or more bound courses of one university, none named); both live fees are made to differ, so the writer would write either. Course B's
-- fee resource is held by another owner, so the cycle's fee writer writes A and finds B fenced.
--   In either join order (A's scope joined by B's, and B's by A's: the run scope is {"fees": [A, B]} both ways), and on two repeat reads:
--   unit A shows one receipt (A) and no hold; unit B shows no receipt and one HELD:FENCED hold. The run answer's shared HELD:FENCED count is
--   never copied to a unit; the cycle report keeps the fenced course by course and field.
-- The replacement proof stays in s2119. Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare j uuid; p uuid; cs uuid[]; ca uuid; cb uuid; run uuid; cy uuid; a jsonb; y pipeline.mdg_cycles; ctry uuid; wnd int; t_read timestamptz;
        sa jsonb; sb jsonb; w1 jsonb; w2 jsonb; nfee int; nint int; st1 jsonb; st2 jsonb; o jsonb; pa jsonb; pb jsonb; pa2 jsonb; pb2 jsonb;
        fen jsonb; led_f uuid[]; ord int;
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


  for ord in 1 .. 2 loop
    begin
      sa := security.ondemand_write_scope_v1(jsonb_build_object('write_scope', jsonb_build_object('course_ids', jsonb_build_array(ca), 'fields', jsonb_build_array('fees'))), array[p], p);
      sb := security.ondemand_write_scope_v1(jsonb_build_object('write_scope', jsonb_build_object('course_ids', jsonb_build_array(cb), 'fields', jsonb_build_array('fees'))), array[p], p);
      w1 := case ord when 1 then security.ondemand_run_write_scope_join_v1(jsonb_build_object('ondemand', jsonb_build_object('write_scope', sa)), sb)
                     else security.ondemand_run_write_scope_join_v1(jsonb_build_object('ondemand', jsonb_build_object('write_scope', sb)), sa) end -> 'ondemand' -> 'write_scope';
      if (select array_agg(x::uuid order by x) from jsonb_array_elements_text(w1 -> 'fees') x) is distinct from (select array_agg(z order by z) from unnest(array[ca, cb]) z)
         or coalesce(jsonb_array_length(case when jsonb_typeof(w1 -> 'intakes') = 'array' then w1 -> 'intakes' end), 0) <> 0 then
        raise exception '(%) the joined fees scope is not A and B only: %', ord, w1; end if;
      -- B's fee resource is held by another owner
      fen := security.mdg_fence_claim_many_v1(array[cb], 'fees', 's2117d other owner');
      perform set_config('mdg.claims', '{}', true);
      if jsonb_array_length(fen -> 'claimed') <> 1 then raise exception '(%) test setup: B could not be fenced: %', ord, fen; end if;
      insert into pipeline.mdg_cycles (country_id, provider_ids, state, jobs, job_domains, report, requested_by, reason)
      values (ctry, array[p], 'reading', jsonb_build_array(j), jsonb_build_object(j::text, 'fees'), '{}'::jsonb, 's2117d test', 's2117d test') returning id into cy;
      update pipeline.university_runs set stage_state = coalesce(stage_state, '{}'::jsonb) || jsonb_build_object('cycle', cy, 'ondemand', jsonb_build_object('write_scope', w1))
       where id = run;
      a := security.mdg_cycle_admit_v1(cy);
      select * into y from pipeline.mdg_cycles where id = cy;
      led_f := array(select distinct w.course_id from pipeline.mdg_cycle_writes w where w.cycle_id = cy and w.domain = 'fees');
      if led_f is distinct from array[ca] then raise exception '(%) the fee writer did not write A only: % (A %, B %)', ord, led_f, ca, cb; end if;
      if not exists (select 1 from jsonb_array_elements(y.report -> 'fees') e, jsonb_array_elements(coalesce(e -> 'held_courses', '[]'::jsonb)) h
                      where h ->> 'course_id' = cb::text) then
        raise exception '(%) the cycle report does not keep B as fenced: %', ord, left((y.report -> 'fees')::text, 600); end if;
      st1 := security.ondemand_run_fields_v1(run, route);
      o := st1 -> 'fees';
      if coalesce((o -> 'held_by_reason' ->> 'HELD:FENCED')::int, 0) <> 1 then raise exception '(%) test setup: the run answer does not hold one fenced course: %', ord, left(o::text, 500); end if;
      pa := security.admit_now_unit_project_v1(o, cy, 'fees', array[ca]);
      pb := security.admit_now_unit_project_v1(o, cy, 'fees', array[cb]);
      st2 := security.ondemand_run_fields_v1(run, route);
      pa2 := security.admit_now_unit_project_v1(st2 -> 'fees', cy, 'fees', array[ca]);
      pb2 := security.admit_now_unit_project_v1(st2 -> 'fees', cy, 'fees', array[cb]);
      if pa is distinct from pa2 or pb is distinct from pb2 then raise exception '(%) two reads of the units differ', ord; end if;
      if jsonb_array_length(pa -> 'receipts') <> 1 or pa -> 'receipts' -> 0 ->> 'course_id' is distinct from ca::text
         or (pa -> 'held_by_reason') ? 'HELD:FENCED' then
        raise exception '(%) unit A is not one receipt and no hold: %', ord, left(pa::text, 600); end if;
      if jsonb_array_length(pb -> 'receipts') <> 0 or coalesce((pb -> 'held_by_reason' ->> 'HELD:FENCED')::int, 0) <> 1 then
        raise exception '(%) unit B is not no receipt and one hold: %', ord, left(pb::text, 600); end if;
      raise exception 's2117d-undo';
    exception when raise_exception then if sqlerrm <> 's2117d-undo' then raise; end if;
    end;
  end loop;

  raise exception 'CF-DBTEST-PASSED s2117d (joined fees for A and B in both orders: A one receipt and no hold, B no receipt and one fenced hold)';
end $t$;
