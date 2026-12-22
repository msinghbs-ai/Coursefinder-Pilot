-- CF-247 s2102 open runs no longer refuse on-demand reads; a monitor event never starts a run (COORD-S1 release 91 §1), rolled back. Universities,
-- runs and events are picked at run time (no fixed id); requests copy the newest request's scope, steps and preview.
--   (1) a university whose only open run is an open changed_pages run: the on-demand start is not refused; the open run is ended by the run start's
--       governed supersede (stop recorded) and an on-demand run starts;
--   (2) a university with a stale run (ended_at set, state not terminal): it is not an open run; the start is not refused;
--   (3) an open on-demand run with other steps still refuses (one writer);
--   (4) a monitor event on an adapter source starts no run and is marked for the next on-demand read.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_tpl pipeline.ondemand_requests; v_p1 uuid; v_run1 uuid; v_p2 uuid; q1 uuid; q2 uuid; q3 uuid; r jsonb; v_ev pipeline.monitor_events; v_n int;
        v_sub text[];
begin
  select * into v_tpl from pipeline.ondemand_requests order by requested_at desc limit 1;
  if v_tpl.id is null then raise exception 'test setup: no on-demand request to copy'; end if;

  -- (1) an open changed_pages run that has fetched nothing
  select u.provider_id, u.id into v_p1, v_run1 from pipeline.university_runs u
   where u.trigger = 'changed_pages' and not u.sandbox and u.state in ('mapping', 'planned') and u.ended_at is null
     and not exists (select 1 from pipeline.university_runs o where o.provider_id = u.provider_id and not o.sandbox and o.id <> u.id
                       and o.state not in ('done', 'failed', 'refused', 'mapping', 'planned'))
   order by u.started_at desc limit 1;
  if v_p1 is null then raise exception 'test setup: no university whose open run is a changed_pages run'; end if;
  insert into pipeline.ondemand_requests (scope, provider_ids, steps, preview, overrides) values (v_tpl.scope, array[v_p1], v_tpl.steps, v_tpl.preview, v_tpl.overrides) returning id into q1;
  insert into pipeline.ondemand_request_starts (request_id, provider_id) values (q1, v_p1);
  r := security.ondemand_start_one_v1(q1, v_p1);
  if r->>'state' <> 'started' then raise exception 'an open changed_pages run refused the on-demand read: %', r; end if;
  if (select state from pipeline.university_runs where id = v_run1) <> 'failed' or (select report->>'stop' from pipeline.university_runs where id = v_run1) not like 'SUPERSEDED by run%' then
    raise exception 'the changed_pages run was not ended by the governed supersede: %', (select row(state, report->>'stop') from pipeline.university_runs where id = v_run1); end if;

  -- (3) the open on-demand run with other steps still refuses
  v_sub := (select array_agg(s) from (select s from unnest(v_tpl.steps) s where s <> 'currency_validator' limit 1) z);
  if cardinality(v_tpl.steps) > 1 and v_sub is not null then
    insert into pipeline.ondemand_requests (scope, provider_ids, steps, preview, overrides) values (v_tpl.scope, array[v_p1], v_sub, v_tpl.preview, v_tpl.overrides) returning id into q3;
    insert into pipeline.ondemand_request_starts (request_id, provider_id) values (q3, v_p1);
    r := security.ondemand_start_one_v1(q3, v_p1);
    if r->>'state' not in ('refused', 'joined') or (r->>'state' = 'refused' and r->>'refused' not like 'INCOMPATIBLE_OPEN_RUN%') then
      raise exception 'an open on-demand run did not keep one writer: %', r; end if;
  end if;

  -- (2) a stale run: ended_at set, state not terminal
  select u.provider_id into v_p2 from pipeline.university_runs u
   where not u.sandbox and u.state not in ('done', 'failed', 'refused') and u.ended_at is not null and u.provider_id <> v_p1
     and not exists (select 1 from pipeline.university_runs o where o.provider_id = u.provider_id and not o.sandbox and o.ended_at is null
                       and o.state in ('fetching', 'reading', 'admitting'))
   order by u.started_at desc limit 1;
  if v_p2 is null then
    -- none left live: plant one on another university (rolled back)
    select p.id into v_p2 from catalogue.providers p where p.id <> v_p1 and p.lifecycle_status = 'active'
       and not exists (select 1 from pipeline.university_runs o where o.provider_id = p.id and not o.sandbox and o.state not in ('done', 'failed', 'refused'))
     order by p.id limit 1;
    insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, state, ended_at) values (v_p2, 'scheduled', 's2102 test stale run', 's2102-test', 'planned', now() - interval '1 day');
  end if;
  insert into pipeline.ondemand_requests (scope, provider_ids, steps, preview, overrides) values (v_tpl.scope, array[v_p2], v_tpl.steps, v_tpl.preview, v_tpl.overrides) returning id into q2;
  insert into pipeline.ondemand_request_starts (request_id, provider_id) values (q2, v_p2);
  r := security.ondemand_start_one_v1(q2, v_p2);
  if r->>'state' <> 'started' then raise exception 'a stale ended run refused the on-demand read: %', r; end if;

  -- (4) a monitor event starts no run
  select e.* into v_ev from pipeline.monitor_events e
   where exists (select 1 from pipeline.monitor_adapter_sources a join pipeline.monitor_routes rr using (source_class) where a.provider_id = e.provider_id and a.url = split_part(e.url, '#', 1))
   order by e.id desc limit 1;
  if v_ev.id is null then raise exception 'test setup: no monitor event on an adapter source'; end if;
  select count(*) into v_n from pipeline.university_runs;
  delete from pipeline.monitor_refresh_runs where event_id = v_ev.id;  -- rolled back: the event is new to the attach
  r := security.monitor_attach_v1(v_ev, coalesce(v_ev.evidence_id, gen_random_uuid()));
  if (select count(*) from pipeline.university_runs) <> v_n or r->>'outcome' <> 'marked_for_ondemand' or jsonb_array_length(r->'marked_for_ondemand') = 0
     or jsonb_array_length(r->'runs') <> 0 then
    raise exception 'a monitor event started a run or marked nothing: %', r; end if;

  raise exception 'CF-DBTEST-PASSED s2102: changed_pages and stale runs no longer refuse on-demand reads (governed supersede), an on-demand run keeps one writer, a monitor event starts no run';
end $t$;
