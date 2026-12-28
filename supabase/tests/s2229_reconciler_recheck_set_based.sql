-- Guards: CF-247 s2229 Reconciler-RecheckSetBased (COORD-S1 release 377 §1; S1-Build FINDING 29 Dec 00:52). Run after the migration, then rolled back.
-- The live case: rule validator_consumer_stale_refresh and its 142 refresh requests, read as they are. Three fixture courses are added inside
-- this transaction only, chosen by course id order among courses with consumer_not_showing outcomes, no action of this rule and a refresh
-- request already made after their newest receipt (so the firing's refresh step leaves them alone):
--   P  a request_refresh before all its outcomes (at least flag_after_rechecks after it): must be flagged;
--   S  a request_refresh with one outcome fewer than flag_after_rechecks after it: must not be flagged;
--   F  as P, but already flagged after its request: must not be flagged again.
--   (A) speed: one whole reconciler firing answers well inside the call limit (it ran into the 120 s timeout before s2229).
--   (B) same flags on the same data: the old per-course recheck, written out exactly as before s2229 (count first, then the flag test),
--       is run over every request before the firing; the firing flags exactly those courses, less any course the firing's own refresh
--       step asks to refresh again (its newest request is then this firing's, with no outcome after it, under the old loop too).
--   (C) each flag the firing raised has its raise_flag recovery row; no refresh row moved for the fixtures; the answer keeps its keys.
--   (D) the validator's qualified set, the D74 build key and the active jobs are unchanged.
-- Every assertion is null-safe (is distinct from). Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  k constant text := 'validator_consumer_stale_refresh';
  rr pipeline.recovery_rules; v_need int; v_ts timestamptz[];
  c_p text; c_s text; c_f text; v_cands text[];
  v_exp text[]; v_req_now text[]; v_got text[]; r jsonb; t0 timestamptz; ms_old numeric; ms_new numeric; n_old int := 0; q record; n int;
  v_vmd5 text; v_bkey text; v_cron bigint;
begin
  select * into rr from pipeline.recovery_rules where rule_key = k;
  if rr.rule_key is null or not rr.is_on then raise exception 's2229 setup: rule % not found or not on', k; end if;
  v_need := coalesce((rr.action->>'flag_after_rechecks')::int, 2);
  v_vmd5 := security.pilot_write_validator_md5_v1(); v_bkey := security.d74_build_key_v1();
  select count(*) into v_cron from cron.job where active;

  -- fixtures: three courses with at least v_need + 1 outcomes, no action of this rule, and a refresh request already made after their
  -- newest receipt (so the firing's own refresh step does not ask for them again)
  v_cands := array(
    select g.cid from (
      select e.detail->>'course_id' cid, max(o.receipt_at) mr from pipeline.pilot_write_outcomes o join pipeline.admin_control_events e on e.id = o.receipt_event_id
       where o.reason = 'consumer_not_showing' and (e.detail->>'course_id') ~ '^[0-9a-f-]{36}$'
         and not exists (select 1 from pipeline.recovery_actions a where a.rule_key = k and a.scope_key = e.detail->>'course_id')
       group by 1 having count(*) >= v_need + 1) g
     where exists (select 1 from search.course_refresh_requests x where x.course_id = g.cid::uuid and x.requested_at >= g.mr)
     order by 1 limit 3);
  if coalesce(cardinality(v_cands), 0) < 3 then raise exception 's2229 setup: % fixture courses found, 3 needed', coalesce(cardinality(v_cands), 0); end if;
  c_p := v_cands[1]; c_s := v_cands[2]; c_f := v_cands[3];
  for q in select x c, ord from unnest(v_cands) with ordinality u(x, ord) loop
    v_ts := array(select o.validated_at from pipeline.pilot_write_outcomes o join pipeline.admin_control_events e on e.id = o.receipt_event_id
                   where o.reason = 'consumer_not_showing' and e.detail->>'course_id' = q.c order by 1);
    n := cardinality(v_ts);
    if q.ord = 2 then
      -- S: at most v_need - 1 outcomes after the request (fewer when outcomes share that time)
      insert into pipeline.recovery_actions (rule_key, scope_key, action, at) values (k, q.c, 'request_refresh', v_ts[n - v_need + 1]);
    else
      insert into pipeline.recovery_actions (rule_key, scope_key, action, at) values (k, q.c, 'request_refresh', v_ts[1] - interval '1 second');
      if q.ord = 3 then insert into pipeline.recovery_actions (rule_key, scope_key, action, at) values (k, q.c, 'raise_flag', v_ts[1]); end if;
    end if;
  end loop;

  -- (B) the old recheck exactly as before s2229, course by course, over every request (count first, then the flag test)
  t0 := clock_timestamp();
  v_exp := '{}';
  for q in select a2.scope_key, max(a2.at) at from pipeline.recovery_actions a2 where a2.rule_key = k and a2.action = 'request_refresh' group by 1 loop
    -- the flag test first only to keep the test inside the call limit: the old condition is an AND, so its answer is the same
    if not exists (select 1 from pipeline.recovery_actions a3 where a3.rule_key = k and a3.scope_key = q.scope_key and a3.action = 'raise_flag' and a3.at > q.at) then
      n_old := n_old + 1;
      if (select count(*) from pipeline.pilot_write_outcomes o join pipeline.admin_control_events e on e.id = o.receipt_event_id
           where e.detail->>'course_id' = q.scope_key and o.validated_at > q.at and o.reason = 'consumer_not_showing') >= v_need then
        v_exp := v_exp || q.scope_key;
      end if;
    end if;
  end loop;
  ms_old := round(extract(epoch from clock_timestamp() - t0) * 1000);
  if not (c_p = any (v_exp)) or c_s = any (v_exp) or c_f = any (v_exp) then
    raise exception 's2229 setup: the old recheck does not answer the fixtures as built (expected %)', v_exp; end if;

  -- (A) one whole firing
  t0 := clock_timestamp();
  r := security.reconciler_tick_v1();
  ms_new := round(extract(epoch from clock_timestamp() - t0) * 1000);
  if r->>'skipped' is not null then raise exception 's2229 (A): a live reconciler firing holds the lock; run again outside minutes :03 to :06 and :33 to :36'; end if;
  if (r->>'ok')::boolean is distinct from true then raise exception 's2229 (A): answer %', r; end if;
  if ms_new > 60000 then raise exception 's2229 (A): % ms for one firing, not inside the budget (%)', ms_new, r; end if;
  if r ? 'deferred' then raise exception 's2229 (A): the recheck was deferred at % ms (%)', ms_new, r; end if;

  -- (B) same flags: the firing's raise_flag rows (written at this transaction's now()) equal the old answer, less the courses the
  -- firing's own refresh step asked to refresh again
  v_req_now := array(select a.scope_key from pipeline.recovery_actions a where a.rule_key = k and a.action = 'request_refresh' and a.at = now());
  v_exp := array(select x from unnest(v_exp) x where x <> all (v_req_now) order by 1);
  v_got := array(select a.scope_key from pipeline.recovery_actions a where a.rule_key = k and a.action = 'raise_flag' and a.at = now() order by 1);
  if v_got is distinct from v_exp then raise exception 's2229 (B): the firing flagged %, the old recheck %', v_got, v_exp; end if;
  if not (c_p = any (v_got)) or c_s = any (v_got) or c_f = any (v_got) then raise exception 's2229 (B): fixtures P %, S %, F % in %', c_p, c_s, c_f, v_got; end if;

  -- (C)
  if (select count(*) from pipeline.recovery_actions a where a.rule_key = k and a.scope_key in (c_p, c_s, c_f) and a.action = 'raise_flag' and a.at = now()) is distinct from 1::bigint then
    raise exception 's2229 (C): fixture raise_flag rows are not P alone'; end if;
  if (select count(*) from pipeline.recovery_actions a where a.rule_key = k and a.scope_key in (c_p, c_s, c_f) and a.action = 'request_refresh') is distinct from 3::bigint then
    raise exception 's2229 (C): the fixtures'' refresh rows moved'; end if;
  if not (r ? 'actions' and r ? 'daily_cycle' and r ? 'seconds' and r->'actions' ? k) then raise exception 's2229 (C): answer keys %', r; end if;

  -- (D)
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 then raise exception 's2229 (D): the validator md5 moved'; end if;
  if security.d74_build_key_v1() is distinct from v_bkey then raise exception 's2229 (D): the D74 build key moved'; end if;
  if (select count(*) from cron.job where active) is distinct from v_cron then raise exception 's2229 (D): the active jobs moved'; end if;
  raise exception 'CF-DBTEST-PASSED s2229: A one firing % ms (%); B old recheck % ms over % open requests, flags % equal (fixtures P flagged, S and F not; % refreshed again this firing); C rows as expected; D validator %, build key %, % active jobs unchanged',
    ms_new, r->'actions', ms_old, n_old, coalesce(cardinality(v_got), 0), coalesce(cardinality(v_req_now), 0), left(v_vmd5, 8), left(v_bkey, 8), v_cron;
end $t$;
