-- CF-247 s2140 a dead AI read lease is released so Read now starts again (COORD-S1 release 115 §3, release 116 item 3; S3-Build QA HOLD on #2463
-- at 3692cd4c, 21 Dec 2026 20:18:47, item 3), rolled back. The shape is taken from the live store, none named: a university whose only
-- entry-requirements work in flight is a lease that ran out more than enrich.lease_dead_after_minutes ago with nothing claiming it (498596-shaped:
-- state leased, attempts under the cap, no dispatch), and one of those courses, whose Read now plan would queue once the lease is gone.
--   (1) before: the Read now plan for the course answers in_progress (the dead lease counts as a read in flight);
--   (2) a live lease planted beside it (another copy of the row, lease running) and the university's reviewer packets are not touched by the
--       release, nor is a dead lease of another university; a blank reason is refused INVALID_INPUT;
--   (3) security.aer_read_now_v1 for the course releases the university's dead leases first (failed, reason kept, one enrich_lease_released
--       event listing them) and starts a read of the course (outcome queued, a read_course started);
--   (4) the reviewer packets are unchanged.
-- A missing prerequisite fails the test (s2140-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back; nothing is dispatched.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_min int := security.pipeline_num_v1('enrich.lease_dead_after_minutes', 60)::int;
        cand record; p uuid; c uuid; actor uuid; dead bigint[]; rev jsonb; rev_after jsonb; other bigint; live bigint; v jsonb; r jsonb; e text; tries int := 0;
begin
  -- a university whose only entry-requirements work in flight is dead leases, and a course of them whose plan queues once they are released
  for cand in
    select f.provider_id pid, min(f.course_id::text)::uuid cid from pipeline.field_enrich_items f
     where f.field = 'entry_requirements' and f.state = 'leased' and f.leased_until < now() - make_interval(mins => v_min) and f.course_id is not null
       and not exists (select 1 from pipeline.field_enrich_items x where x.provider_id = f.provider_id and x.field = 'entry_requirements'
                         and (x.state in ('queued', 'waiting', 'ai') or (x.state = 'leased' and x.leased_until >= now() - make_interval(mins => v_min))))
       and not exists (select 1 from pipeline.entry_matrix_runs mr where mr.provider_id = f.provider_id and mr.state in ('queued', 'leased'))
       and not exists (select 1 from pipeline.entry_matrix_sources s where s.provider_id = f.provider_id and s.status in ('found', 'reading'))
     group by f.provider_id order by f.provider_id limit 10  -- fixed: test sample size
  loop
    tries := tries + 1;
    begin
      if (security.aer_read_now_plan_v1(cand.pid, cand.cid) ->> 'outcome') is distinct from 'in_progress' then raise exception 's2140-undo'; end if;
      perform security.enrich_lease_dead_release_v1(cand.pid, 'entry_requirements', 's2140 fixture probe', null);
      if (security.aer_read_now_plan_v1(cand.pid, cand.cid) ->> 'outcome') = 'queued' then p := cand.pid; c := cand.cid; end if;
      raise exception 's2140-undo';
    exception when raise_exception then if sqlerrm <> 's2140-undo' then raise; end if;
    end;
    exit when p is not null;
  end loop;
  if p is null then raise exception 's2140-setup: no university whose only entry-requirements work in flight is a dead lease and whose course plan then queues (% tried)', tries; end if;
  select array_agg(f.id order by f.id) into dead from pipeline.field_enrich_items f
   where f.provider_id = p and f.field = 'entry_requirements' and f.state = 'leased' and f.leased_until < now() - make_interval(mins => v_min);
  select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'state', f.state, 'updated_at', f.updated_at) order by f.id), '[]'::jsonb) into rev
    from pipeline.field_enrich_items f where f.provider_id = p and f.state = 'review';
  select f.id into other from pipeline.field_enrich_items f
   where f.provider_id <> p and f.state = 'leased' and f.leased_until < now() - make_interval(mins => v_min) order by f.id limit 1;

  -- the person Read now runs as (an existing operator of the live jobs; Read now records who asked)
  select a.requested_by into actor from pipeline.admin_jobs a where a.requested_by is not null order by a.created_at desc limit 1;
  if actor is null then raise exception 's2140-setup: no operator to run Read now as'; end if;

  -- (1) before: the dead lease counts as a read in flight
  if (security.aer_read_now_plan_v1(p, c) ->> 'outcome') is distinct from 'in_progress' then raise exception '(1) the plan does not count the dead lease as in flight'; end if;

  -- (2) a live lease beside it, a blank reason, another university (undone)
  begin
    insert into pipeline.field_enrich_items (job_id, provider_id, course_id, field, state, source, tried, evidence_id, storage_path, attempts, leased_until, created_at, updated_at)
    select f.job_id, f.provider_id, oc.id, f.field, 'leased', f.source, f.tried, f.evidence_id, f.storage_path, f.attempts, now() + interval '10 minutes', now(), now()
      from pipeline.field_enrich_items f
      cross join lateral (select x.id from catalogue.courses x where x.provider_id = f.provider_id and x.lifecycle_status = 'active'
                             and not exists (select 1 from pipeline.field_enrich_items y where y.job_id = f.job_id and y.course_id = x.id and y.field = f.field)
                           order by x.id limit 1) oc  -- another course of the university in the same job (one row per job, course and field)
     where f.id = dead[1]
    returning id into live;
    if live is null then raise exception 's2140-setup: the live lease could not be planted'; end if;
    r := security.enrich_lease_dead_release_v1(p, 'entry_requirements', 's2140 rolled-back test', null);
    if (select state from pipeline.field_enrich_items where id = live) <> 'leased' then raise exception '(2) a live lease was released'; end if;
    if (r ->> 'released')::int <> cardinality(dead) then raise exception '(2) released % of % dead leases: %', r ->> 'released', cardinality(dead), r; end if;
    if other is not null and (select state from pipeline.field_enrich_items where id = other) <> 'leased' then raise exception '(2) another university''s lease was released'; end if;
    raise exception 's2140-undo';
  exception when raise_exception then if sqlerrm <> 's2140-undo' then raise; end if;
  end;
  begin
    perform security.enrich_lease_dead_release_v1(p, 'entry_requirements', '   ', null);
    e := null;
  exception when others then e := sqlerrm;
  end;
  if e is null or strpos(e, 'INVALID_INPUT') = 0 then raise exception '(2) a blank reason was not refused: %', e; end if;

  -- (3) Read now for the course releases the dead leases first and starts a read
  v := security.aer_read_now_v1(p, c, 's2140 rolled-back test', actor);
  if v ->> 'outcome' is distinct from 'queued' or not exists (select 1 from jsonb_array_elements(v -> 'started') s where s ->> 'kind' = 'read_course' and s ->> 'course_id' = c::text) then
    raise exception '(3) Read now did not start a read of the course: %', left(v::text, 600); end if;
  if exists (select 1 from pipeline.field_enrich_items f where f.id = any (dead) and (f.state <> 'failed' or strpos(f.reason, 'released: ') = 0 or f.leased_until is not null)) then
    raise exception '(3) a dead lease was not released with its reason'; end if;
  if not exists (select 1 from pipeline.admin_control_events a where a.action = 'enrich_lease_released' and a.target = p::text
                   and (select array_agg(x::bigint order by x::bigint) from jsonb_array_elements_text(a.detail -> 'items') x) = dead) then
    raise exception '(3) no enrich_lease_released event listing the released leases'; end if;
  if other is not null and (select state from pipeline.field_enrich_items where id = other) <> 'leased' then raise exception '(3) another university''s lease was released'; end if;

  -- (4) the reviewer packets are unchanged
  select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'state', f.state, 'updated_at', f.updated_at) order by f.id), '[]'::jsonb) into rev_after
    from pipeline.field_enrich_items f where f.id in (select (x ->> 'id')::bigint from jsonb_array_elements(rev) x);
  if rev_after is distinct from rev then raise exception '(4) a reviewer packet changed: % -> %', rev, rev_after; end if;

  raise exception 'CF-DBTEST-PASSED s2140 (university %, course %, % dead lease(s) released, % reviewer packet(s) kept, % tried)', p, c, cardinality(dead), jsonb_array_length(rev), tries;
end $t$;
