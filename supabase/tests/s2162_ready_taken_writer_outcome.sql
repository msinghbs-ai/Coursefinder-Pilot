-- CF-247 s2162 A READY fee or intake key counts as taken only when its cycle's writer returned an outcome row for the course (COORD-S1 release
-- 139), rolled back.
--   (1) for a one-in-eight sample (by outcome id) of the fee and intake keys whose latest READY is in the look-back, security.mdg_ready_taken_v1 equals the s2155 test plus the s2162
--       rule computed here from the cycle reports (an outcome row, or no outcome lists, or the one retry, or a served scope): no key differs;
--   (2) at least one key the s2155 test counted as taken now is not, and every such key has no outcome row, outcome lists, no retry reason and
--       no active value for its scope;
--   (3) negative controls: no key with an outcome row and no key from a cycle without outcome lists changes;
--   (4) the dry count of security.mdg_stranded_reroute_v1 is above zero; applied to the university of one changed key, it re-routes that key
--       READY with the reason baseline_not_written in one receipt.
-- A missing prerequisite fails the test (s2162-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back. No temporary table.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_days int := greatest(1, security.pipeline_num_v1('mdg.stranded_lookback_days', 3)::int);
        s jsonb; v_key record; v_dry jsonb; v_app jsonb; v_last record;
begin
  with r as materialized (
    select o.id, o.entity_type, o.entity_id, o.domain, o.scope_key, o.reason, o.recorded_at,
           security.mdg_key_served_v1(o.entity_type, o.entity_id, o.domain, o.scope_key) served
      from pipeline.source_check_outcomes o
     where o.routed = 'READY' and o.entity_type = 'course' and o.domain in ('fees', 'intakes') and o.recorded_at > now() - make_interval(days => v_days)
       and o.id % 8 = 0  -- fixed: a one-in-eight sample (materialised steps) keeps the proof inside the statement limit
       and o.id = (select max(o2.id) from pipeline.source_check_outcomes o2 where o2.entity_type = o.entity_type and o2.entity_id = o.entity_id
                      and o2.domain = o.domain and o2.scope_key = o.scope_key and o2.routed = 'READY')
  ), c as materialized (
    select r.id, y.ended_at is null running,
           (y.admitted_at is not null and security.ondemand_write_scope_allows_v1(w.ws, r.domain)
            and coalesce(r.entity_id = any (security.ondemand_write_scope_courses_v1(w.ws, r.domain)), true) and not wr.failed) admitted_ok,
           wr.lists, wr.has_row
      from r
      join pipeline.mdg_cycles y on y.started_at <= r.recorded_at and r.recorded_at <= coalesce(y.ended_at, 'infinity'::timestamptz)
                                and pg_input_is_valid(y.bursts -> r.domain ->> 'burst_id', 'uuid')
      join pipeline.mdg_burst_cohort k on k.burst_id = (y.bursts -> r.domain ->> 'burst_id')::uuid and k.entity_type = r.entity_type
                                      and k.entity_id = r.entity_id and k.domain = r.domain and k.scope_key = r.scope_key
      left join lateral (select case when jsonb_typeof(u.stage_state -> 'ondemand' -> 'write_scope') = 'object' then u.stage_state -> 'ondemand' -> 'write_scope' end ws
                           from pipeline.university_runs u
                          where u.stage_state ? 'cycle' and u.stage_state ->> 'cycle' = y.id::text and jsonb_typeof(u.stage_state -> 'ondemand') = 'object'
                          order by u.started_at desc limit 1) w on true
      cross join lateral (select coalesce(bool_or(jsonb_typeof(j -> 'outcomes') = 'array'), false) lists,
                                 coalesce(bool_or(oc ->> 'course_id' = r.entity_id::text and oc ->> 'key' like 'failed:%'), false) failed,
                                 coalesce(bool_or(oc ->> 'course_id' = r.entity_id::text and oc ->> 'key' not like 'failed:%'), false) has_row
                            from jsonb_array_elements(case when jsonb_typeof(y.report -> r.domain) = 'array' then y.report -> r.domain else '[]'::jsonb end) j
                            left join lateral jsonb_array_elements(case when jsonb_typeof(j -> 'outcomes') = 'array' then j -> 'outcomes' else '[]'::jsonb end) oc on true) wr
  ), f as materialized (
    select r.*, coalesce(bool_or(c.running or c.admitted_ok), false) old_taken,
           coalesce(bool_or(c.running or (c.admitted_ok and (c.has_row or not c.lists or r.reason = 'baseline_not_written'
                                                             or r.served))), false) expected,
           coalesce(bool_or(c.admitted_ok and c.has_row), false) any_row, coalesce(bool_or(c.admitted_ok and not c.lists), false) no_lists
      from r left join c on c.id = r.id group by r.id, r.entity_type, r.entity_id, r.domain, r.scope_key, r.reason, r.recorded_at, r.served
  ), g as (select f.*, security.mdg_ready_taken_v1(f.id) taken from f)
  select jsonb_build_object('keys', count(*), 'differ', count(*) filter (where taken <> expected),
                            'flipped', count(*) filter (where old_taken and not taken),
                            'flipped_fees', count(*) filter (where old_taken and not taken and domain = 'fees'),
                            'flipped_intakes', count(*) filter (where old_taken and not taken and domain = 'intakes'),
                            'flipped_bad', count(*) filter (where old_taken and not taken and (any_row or no_lists or served or reason = 'baseline_not_written')),
                            'row_changed', count(*) filter (where any_row and old_taken and not taken),
                            'row_kept', count(*) filter (where any_row and taken),
                            'nolist_changed', count(*) filter (where no_lists and old_taken and not taken),
                            'nolist_kept', count(*) filter (where no_lists and taken),
                            'served_kept', count(*) filter (where served and old_taken and taken and not any_row),
                            'newly_taken', count(*) filter (where taken and not old_taken))
    into s from g;
  if coalesce((s ->> 'keys')::int, 0) = 0 then raise exception 's2162-setup: no READY fee or intake key in the look-back: %', s; end if;
  -- (1)
  if (s ->> 'differ')::int <> 0 then raise exception '(1) % keys differ from the s2155 test plus the s2162 rule: %', s ->> 'differ', s; end if;
  if (s ->> 'newly_taken')::int <> 0 then raise exception '(1) % keys not taken under s2155 are taken now: %', s ->> 'newly_taken', s; end if;
  -- (2)
  if (s ->> 'flipped')::int = 0 then raise exception '(2) no key the s2155 test counted as taken is untaken now: %', s; end if;
  if (s ->> 'flipped_bad')::int <> 0 then raise exception '(2) % untaken keys have an outcome row, no lists, the retry reason or a served scope: %', s ->> 'flipped_bad', s; end if;
  -- (3)
  if (s ->> 'row_changed')::int <> 0 or (s ->> 'nolist_changed')::int <> 0 then raise exception '(3) a negative control changed: %', s; end if;
  if (s ->> 'row_kept')::int = 0 or (s ->> 'nolist_kept')::int = 0 then raise exception 's2162-setup: a negative control has no key: %', s; end if;
  -- (4)
  v_dry := security.mdg_stranded_reroute_v1(null, false, null, null);
  if coalesce((v_dry #>> '{stranded,keys}')::int, 0) = 0 then raise exception '(4) the dry count finds no stranded key: % (%)', v_dry, s; end if;
  select l.entity_type, l.entity_id, l.domain, l.scope_key, c.provider_id into v_key
    from (select distinct o.entity_type, o.entity_id, o.domain, o.scope_key from pipeline.source_check_outcomes o
           where o.routed = 'READY' and o.entity_type = 'course' and o.domain in ('fees', 'intakes') and o.recorded_at > now() - make_interval(days => v_days)) kk
    join catalogue.courses c on c.id = kk.entity_id and c.lifecycle_status = 'active'
    cross join lateral (select o.* from pipeline.source_check_outcomes o where o.entity_type = kk.entity_type and o.entity_id = kk.entity_id
                          and o.domain = kk.domain and o.scope_key = kk.scope_key order by o.id desc limit 1) l
    cross join lateral (select o.id from pipeline.source_check_outcomes o where o.entity_type = kk.entity_type and o.entity_id = kk.entity_id
                          and o.domain = kk.domain and o.scope_key = kk.scope_key and o.routed = 'READY' order by o.id desc limit 1) rd
   where l.routed = 'UNCHANGED_EVIDENCE' and l.evidence_id is not null and l.content_sha256 is not null
     and not security.mdg_ready_taken_v1(rd.id) and not security.mdg_key_served_v1(kk.entity_type, kk.entity_id, kk.domain, kk.scope_key)
   order by kk.entity_id, kk.domain, kk.scope_key limit 1;
  if v_key.entity_id is null then raise exception '(4) no stranded key with stored evidence to re-route: % (%)', v_dry, s; end if;
  v_app := security.mdg_stranded_reroute_v1(array[v_key.provider_id], true, 's2162 rolled-back test', 's1-build-test');
  if coalesce((v_app ->> 'ready')::int, 0) < 1 or v_app ->> 'receipt' is null then raise exception '(4) the pass did not re-route: %', v_app; end if;
  select o.routed, o.reason into v_last from pipeline.source_check_outcomes o where o.entity_type = v_key.entity_type and o.entity_id = v_key.entity_id
     and o.domain = v_key.domain and o.scope_key = v_key.scope_key order by o.id desc limit 1;
  if v_last.routed is distinct from 'READY' or v_last.reason is distinct from 'baseline_not_written' then
    raise exception '(4) the stranded key was not re-routed READY baseline_not_written: % % (%)', v_last.routed, v_last.reason, v_app;
  end if;
  raise exception 'CF-DBTEST-PASSED s2162 keys=% dry=% applied=%', s, v_dry -> 'stranded', v_app - 'receipt' - 'stranded';
end $t$;
