-- CF-247 s2157 a released dead lease keeps its release reason on the item, and Read now's queuing depends on the release line (S3-Build QA HOLD on
-- #2478 at 48c917a, 22 Dec 2026 04:20:52, both items), rolled back. The shape is taken from the live store, none named.
--   (1) a dead lease whose earlier reason is already full (300 characters, planted inside the test): the release leaves the item failed with a
--       reason of at most 300 characters that ends "released: <the supplied reason>" and still starts with the earlier reason; the
--       enrich_lease_released event lists it with the supplied reason;
--   (2) control of the Read now path: with the release line taken out of security.aer_read_now_v1 (the old call path, inside an undone block),
--       Read now for a course whose only entry-requirements work in flight is dead leases stays in_progress, the dead leases stay leased and no
--       read is started (the dead lease still blocks queuing);
--   (3) with the live definition, the same Read now queues a read of the course and the dead leases are released with the release marker.
-- A missing prerequisite fails the test (s2157-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back; nothing is dispatched.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_min int := security.pipeline_num_v1('enrich.lease_dead_after_minutes', 60)::int;
        full_reason text := repeat('s2157 earlier reason ', 15);  -- planted: more than the item's 300 characters
        why text := 's2157 rolled-back release reason';
        d record; r jsonb; it record; cand record; p uuid; c uuid; actor uuid; dead bigint[]; v jsonb; def text; old_def text; tries int := 0;
begin
  -- (1) the release reason is kept whole when the earlier reason is full
  select f.id, f.provider_id, f.field into d from pipeline.field_enrich_items f
   where f.state = 'leased' and f.leased_until is not null and f.leased_until < now() - make_interval(mins => v_min) order by f.id limit 1;
  if d.id is null then raise exception 's2157-setup: no dead lease in the live store'; end if;
  begin
    update pipeline.field_enrich_items set reason = left(full_reason, 300) where id = d.id;  -- fixed: the item reason's length
    r := security.enrich_lease_dead_release_v1(d.provider_id, d.field, why, null);
    select f.state, f.reason, f.leased_until into it from pipeline.field_enrich_items f where f.id = d.id;
    if it.state <> 'failed' or it.leased_until is not null then raise exception '(1) the dead lease was not released: %', it; end if;
    if length(it.reason) > 300 or right(it.reason, length('released: ' || why)) <> 'released: ' || why then  -- fixed: the item reason's length
      raise exception '(1) the release reason was cut off the item: %', it.reason; end if;
    if left(it.reason, 20) <> left(full_reason, 20) then raise exception '(1) the earlier reason was not kept first: %', it.reason; end if;  -- fixed: a prefix to compare
    if not exists (select 1 from pipeline.admin_control_events a where a.id = (r ->> 'event')::bigint and a.action = 'enrich_lease_released'
                     and a.detail -> 'items' @> to_jsonb(array[d.id]) and a.detail ->> 'reason' = why) then
      raise exception '(1) no enrich_lease_released event with the item and the supplied reason: %', r; end if;
    raise exception 's2157-undo';
  exception when raise_exception then if sqlerrm <> 's2157-undo' then raise; end if;
  end;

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
      if (security.aer_read_now_plan_v1(cand.pid, cand.cid) ->> 'outcome') is distinct from 'in_progress' then raise exception 's2157-undo'; end if;
      perform security.enrich_lease_dead_release_v1(cand.pid, 'entry_requirements', 's2157 fixture probe', null);
      if (security.aer_read_now_plan_v1(cand.pid, cand.cid) ->> 'outcome') = 'queued' then p := cand.pid; c := cand.cid; end if;
      raise exception 's2157-undo';
    exception when raise_exception then if sqlerrm <> 's2157-undo' then raise; end if;
    end;
    exit when p is not null;
  end loop;
  if p is null then raise exception 's2157-setup: no university whose only entry-requirements work in flight is a dead lease and whose course plan then queues (% tried)', tries; end if;
  select array_agg(f.id order by f.id) into dead from pipeline.field_enrich_items f
   where f.provider_id = p and f.field = 'entry_requirements' and f.state = 'leased' and f.leased_until < now() - make_interval(mins => v_min);
  select a.requested_by into actor from pipeline.admin_jobs a where a.requested_by is not null order by a.created_at desc limit 1;
  if actor is null then raise exception 's2157-setup: no operator to run Read now as'; end if;

  -- (2) control: the old Read now call path (the release line taken out), undone afterwards; the release helper stays
  def := pg_get_functiondef('security.aer_read_now_v1(uuid,uuid,text,uuid)'::regprocedure);
  old_def := regexp_replace(def, '\n[ \t]*-- CF-247 s2140:[^\n]*\n[ \t]*perform security\.enrich_lease_dead_release_v1\([^;]*p_actor\);', '');
  if old_def = def or strpos(old_def, 'enrich_lease_dead_release_v1') > 0 then raise exception 's2157-setup: the release line of Read now could not be taken out'; end if;
  begin
    execute old_def;
    v := security.aer_read_now_v1(p, c, 's2157 rolled-back control', actor);
    if v ->> 'outcome' = 'queued' or exists (select 1 from jsonb_array_elements(coalesce(v -> 'started', '[]'::jsonb)) s where s ->> 'kind' = 'read_course') then
      raise exception '(2) without the release line Read now still queued a read: %', left(v::text, 600); end if;
    if exists (select 1 from pipeline.field_enrich_items f where f.id = any (dead) and f.state <> 'leased') then
      raise exception '(2) without the release line a dead lease was released'; end if;
    raise exception 's2157-undo';
  exception when raise_exception then if sqlerrm <> 's2157-undo' then raise; end if;
  end;
  if strpos(pg_get_functiondef('security.aer_read_now_v1(uuid,uuid,text,uuid)'::regprocedure), 'perform security.enrich_lease_dead_release_v1(') = 0 then
    raise exception '(2) the live Read now definition was not restored'; end if;

  -- (3) the live path queues and releases with the marker
  v := security.aer_read_now_v1(p, c, 's2157 rolled-back test', actor);
  if v ->> 'outcome' is distinct from 'queued' or not exists (select 1 from jsonb_array_elements(v -> 'started') s where s ->> 'kind' = 'read_course' and s ->> 'course_id' = c::text) then
    raise exception '(3) Read now did not start a read of the course: %', left(v::text, 600); end if;
  if exists (select 1 from pipeline.field_enrich_items f where f.id = any (dead) and (f.state <> 'failed' or strpos(f.reason, 'released: ') = 0 or strpos(f.reason, 's2157 rolled-back test') = 0)) then
    raise exception '(3) a dead lease was not released with its reason'; end if;

  raise exception 'CF-DBTEST-PASSED s2157 (item %, university %, course %, % dead lease(s), control stayed in_progress, % tried)', d.id, p, c, cardinality(dead), tries;
end $t$;
