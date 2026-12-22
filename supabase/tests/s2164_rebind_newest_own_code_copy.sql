-- CF-247 s2164 A rebind binds the newest of the university's stored copies of the address that prints the course's own CRICOS code, and names
-- it (COORD-S1 release 144 (a)), rolled back.
--   (1) among active courses bound by cricos_code, some have a copy of their own address filed under their university, newer than the bound
--       copy, whose latest reading prints the own code; for a sample of them the copy the s1988 search would choose differs from that newest copy;
--   (2) security.course_page_rebind_v2 on the same address binds each sampled course to that newest own-code copy, read, identity cricos_code;
--       the answer and the rebind event name the copy;
--   (3) negative control: courses whose address has no copy filed under the university are bound to the same copy the s1988 search chose;
--   (4) every copy bound in this test prints the course's own code in its latest reading.
-- Control: run without the migration, the test fails at (2) (the s1988 search binds an older course-filed copy).
-- A rebind an existing binding guard refuses keeps the healthy binding (s1988); such a course must not move and is counted apart.
-- A missing prerequisite fails the test (s2164-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back. No temporary table.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_n int := 0; v_diff int := 0; v_ctl int := 0; q record; v_res text; v_g record; v_ev uuid; v_bad text := ''; v_kept int := 0;
begin
  -- (1) and (2): a spread sample of the courses with a newer own-code copy filed under the university
  for q in
    with b as (
      select g.course_id, g.url, c.provider_id pid, upper(c.course_code) code, coalesce(be.captured_at, be.created_at) bound_at
        from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id
        left join pipeline.evidence_artifacts be on be.id = g.evidence_id
       where g.status = 'bound' and g.read_status = 'read' and g.url is not null and c.lifecycle_status = 'active' and g.identity_basis = 'cricos_code'
         and left(md5(g.course_id::text), 2) in ('00', '01', '02', '03')  -- fixed: a one-in-64 spread sample keeps the proof inside the statement limit
         and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('official_url', 'course_url'))
         and not exists (select 1 from pipeline.course_page_blocks k where k.course_id = c.id and k.url = g.url)
         and security.cricos_code_ok_v1(c.provider_id, upper(c.course_code))
    )
    select b.*, n.id new_ev,
           (select e.id from pipeline.evidence_artifacts e
              join lateral (select 1 from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'fields_v1' and x.status = 'ok' limit 1) r on true
             where e.source_url = b.url and e.storage_path is not null
               and (e.entity_id = b.course_id or e.entity_id is null and e.metadata->>'provider_id' = b.pid::text)
             order by e.created_at desc limit 1) old_ev
      from b cross join lateral (
        select e.id, coalesce(e.captured_at, e.created_at) at from pipeline.evidence_artifacts e
          join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'fields_v1' and x.status = 'ok'
                         order by x.recorded_at desc limit 1) r on true
         where e.source_url = b.url and e.storage_path is not null
           and (e.entity_id = b.course_id or e.entity_id = b.pid or e.entity_id is null and e.metadata->>'provider_id' = b.pid::text)
           and (coalesce(r.output->'cricos_codes', '[]'::jsonb) ? b.code or upper(coalesce(r.output->>'cricos', '')) = b.code)
         order by coalesce(e.captured_at, e.created_at) desc, e.created_at desc limit 1) n
     where n.at > b.bound_at
       and exists (select 1 from pipeline.evidence_artifacts e2 where e2.id = n.id and e2.entity_id = b.pid)
     order by md5(b.course_id::text) limit 30  -- fixed: a spread sample keeps the proof inside the statement limit
  loop
    select g.evidence_id into v_ev from pipeline.coverage_course_pages g where g.course_id = q.course_id;
    v_res := security.course_page_rebind_v2(q.course_id, q.url, 'cricos_code', 's2164 rolled-back test');
    select * into v_g from pipeline.coverage_course_pages g where g.course_id = q.course_id;
    -- an existing binding guard that refuses the rebind keeps the healthy binding (s1988): nothing moves, and the course is not counted
    if v_res like 'kept: %' then
      if v_g.evidence_id is distinct from v_ev or v_g.status is distinct from 'bound' or v_g.read_status is distinct from 'read' then
        raise exception '(2) a kept binding moved: course % from % to % (% %): %', q.course_id, v_ev, v_g.evidence_id, v_g.status, v_g.read_status, v_res;
      end if;
      v_kept := v_kept + 1;
      continue;
    end if;
    v_n := v_n + 1;
    if q.old_ev is distinct from q.new_ev then v_diff := v_diff + 1; end if;
    if v_g.evidence_id is distinct from q.new_ev or v_g.identity_basis is distinct from 'cricos_code' or v_g.read_status is distinct from 'read'
       or v_g.status is distinct from 'bound' then
      raise exception '(2) course % bound to % (% %), expected the newest own-code copy %: %', q.course_id, v_g.evidence_id, v_g.identity_basis, v_g.read_status, q.new_ev, v_res;
    end if;
    if position(q.new_ev::text in v_res) = 0 then raise exception '(2) the answer does not name the copy: %', v_res; end if;
    if not exists (select 1 from pipeline.admin_control_events a where a.area = 'coverage' and a.action = 'rebind' and a.target = 'course: ' || q.course_id
                     and a.detail->>'evidence_id' = q.new_ev::text and a.detail ? 'captured_at' and a.created_at >= now()) then
      raise exception '(2) no rebind event names copy % for course %', q.new_ev, q.course_id;
    end if;
  end loop;
  if v_n = 0 then raise exception 's2164-setup: no bound course has a newer own-code copy filed under its university'; end if;
  if v_diff = 0 then raise exception '(1) the s1988 search already chose the newest own-code copy for all % sampled courses', v_n; end if;

  -- (3) negative control: no copy of the address filed under the university; the newest course-filed copy with a reading prints the code
  for q in
    select g.course_id, g.url, x.id old_ev
      from pipeline.coverage_course_pages g join catalogue.courses cc on cc.id = g.course_id
      cross join lateral (select e.id from pipeline.evidence_artifacts e
                            join lateral (select y.output from pipeline.reader_job_results y where y.evidence_id = e.id and y.route = 'fields_v1' and y.status = 'ok'
                                           order by y.recorded_at desc limit 1) r on true
                           where e.source_url = g.url and e.storage_path is not null
                             and (e.entity_id = g.course_id or e.entity_id is null and e.metadata->>'provider_id' = cc.provider_id::text)
                           order by e.created_at desc limit 1) x
     where g.status = 'bound' and g.read_status = 'read' and g.identity_basis = 'cricos_code' and cc.lifecycle_status = 'active'
       and left(md5(g.course_id::text), 2) in ('10', '11', '12', '13')  -- fixed: a one-in-64 spread sample keeps the proof inside the statement limit
       and g.evidence_id = x.id
       and not exists (select 1 from pipeline.evidence_artifacts e3 where e3.source_url = g.url and e3.entity_id = cc.provider_id)
       and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = cc.id and l.field in ('official_url', 'course_url'))
       and not exists (select 1 from pipeline.course_page_blocks k where k.course_id = cc.id and k.url = g.url)
     order by md5(g.course_id::text) limit 10  -- fixed: a spread sample keeps the proof inside the statement limit
  loop
    v_res := security.course_page_rebind_v2(q.course_id, q.url, 'cricos_code', 's2164 rolled-back test (control)');
    v_ctl := v_ctl + 1;
    select g.evidence_id into v_ev from pipeline.coverage_course_pages g where g.course_id = q.course_id;
    if v_ev is distinct from q.old_ev then raise exception '(3) control course % moved from % to %: %', q.course_id, q.old_ev, v_ev, v_res; end if;
  end loop;
  if v_ctl = 0 then raise exception 's2164-setup: no control course found'; end if;

  -- (4) every copy bound by this test prints the own code in its latest reading
  select string_agg(g.course_id::text, ', ') into v_bad
    from pipeline.coverage_course_pages g join catalogue.courses cc on cc.id = g.course_id
    join lateral (select y.output from pipeline.reader_job_results y where y.evidence_id = g.evidence_id and y.route = 'fields_v1' and y.status = 'ok'
                   order by y.recorded_at desc limit 1) r on true
   where g.course_id in (select (a.detail->>'course_id')::uuid from pipeline.admin_control_events a
                          where a.area = 'coverage' and a.action = 'rebind' and a.created_at >= now() and a.detail->>'reason' like 's2164 rolled-back test%')
     and not (coalesce(r.output->'cricos_codes', '[]'::jsonb) ? upper(cc.course_code) or upper(coalesce(r.output->>'cricos', '')) = upper(cc.course_code));
  if v_bad is not null then raise exception '(4) a bound copy does not print the own code: %', v_bad; end if;

  raise exception 'CF-DBTEST-PASSED s2164: % courses rebound to their newest own-code copy (% differ from the s1988 choice); % kept by an existing guard; % controls unchanged', v_n, v_diff, v_kept, v_ctl;
end $t$;
