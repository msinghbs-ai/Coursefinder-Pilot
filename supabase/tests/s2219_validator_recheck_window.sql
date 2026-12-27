-- Guards: CF-247 s2219 Engine-ValidatorBatchBound, the recheck window (COORD-S1 release 310 §3). Run after the migration, then rolled back.
--   (E) on live data: for every receipt inside validator.lookback_days, the latest outcome read the new way (one receipt at a time) equals the
--       view's row (same receipt, same outcome id, state, reason and time), and the recheck candidates (s1742 resumed and ordinary conditions,
--       no limits) read from the view equal the candidates read the new way, receipt for receipt. Candidates outside the window are counted;
--   (T) the new candidate read, as the function runs it for a full run (validator.recheck_batch receipts), timed against the firing's end;
--   (A) the recheck firing (security.pilot_write_validator_tick_v1('recheck')) under the cron job's 120 s statement limit, with three runs of
--       at most 20 receipts: every run finishes and saves its outcomes, none is stopped at the statement limit;
--   (C) the validator's qualified set is unchanged and the current qualification still counts; the view is kept.
-- Ends with CF-DBTEST-PASSED and the figures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects created by this file.
set local statement_timeout = '110s';  -- fixed: (E) reads the old view once (31.8 s on 27 Dec)

do $e$
declare
  v_days int := security.pipeline_num_v1('validator.lookback_days', 14)::int;
  v_minutes int := security.pipeline_num_v1('validator.recheck_minutes', 60)::int;
  t timestamptz := clock_timestamp(); x record;
begin
  with oldl as materialized (
    select l.receipt_event_id, l.id, l.state, l.reason, l.validated_at from pipeline.pilot_write_outcomes_latest_v1 l
  ), win as materialized (
    select e.id from pipeline.admin_control_events e where e.created_at >= now() - make_interval(days => v_days)
  ), newl as materialized (
    select w.id receipt_event_id, l.id, l.state, l.reason, l.validated_at
      from win w cross join lateral (select o.id, o.state, o.reason, o.validated_at from pipeline.pilot_write_outcomes o
                                      where o.receipt_event_id = w.id order by o.id desc limit 1) l
  ), oldw as materialized (
    select o.* from oldl o where o.receipt_event_id in (select id from win)
  ), cand_old as materialized (
    select l.receipt_event_id id, case when l.state = 'cannot_validate' and l.reason in ('consumer_not_showing', 'refresh_not_acknowledged') then 0 else 1 end kind
      from oldl l join pipeline.admin_control_events e on e.id = l.receipt_event_id
      cross join lateral (select case when pg_input_is_valid(e.detail->>'course_id', 'uuid') then (e.detail->>'course_id')::uuid end id) scope
     where l.validated_at < now() - make_interval(mins => v_minutes)
       and ((l.state = 'cannot_validate' and l.reason in ('consumer_not_showing', 'refresh_not_acknowledged')
             and exists (select from pipeline.recovery_actions a where a.rule_key = 'validator_consumer_stale_refresh' and a.action = 'request_refresh'
                          and a.scope_key = scope.id::text and a.at >= e.created_at)
             and exists (select from pipeline.refresh_revisions r where r.course_id = scope.id and r.projection_contract = 'courses'
                          and r.state = 'acknowledged' and r.acknowledged_at > l.validated_at))
         or l.state = 'invalid' or (l.state = 'cannot_validate' and l.reason = 'validator_error'))
    union
    -- the ordinary condition needs no event row (as in s1742)
    select l.receipt_event_id, 1 from oldl l
     where (l.state = 'invalid' or (l.state = 'cannot_validate' and l.reason = 'validator_error')) and l.validated_at < now() - make_interval(mins => v_minutes)
  ), cand_new as materialized (
    select l.receipt_event_id id, case when l.state = 'cannot_validate' and l.reason in ('consumer_not_showing', 'refresh_not_acknowledged') then 0 else 1 end kind
      from newl l join pipeline.admin_control_events e on e.id = l.receipt_event_id
      cross join lateral (select case when pg_input_is_valid(e.detail->>'course_id', 'uuid') then (e.detail->>'course_id')::uuid end id) scope
     where l.validated_at < now() - make_interval(mins => v_minutes)
       and ((l.state = 'cannot_validate' and l.reason in ('consumer_not_showing', 'refresh_not_acknowledged')
             and exists (select from pipeline.recovery_actions a where a.rule_key = 'validator_consumer_stale_refresh' and a.action = 'request_refresh'
                          and a.scope_key = scope.id::text and a.at >= e.created_at)
             and exists (select from pipeline.refresh_revisions r where r.course_id = scope.id and r.projection_contract = 'courses'
                          and r.state = 'acknowledged' and r.acknowledged_at > l.validated_at))
         or l.state = 'invalid' or (l.state = 'cannot_validate' and l.reason = 'validator_error'))
  )
  select (select count(*) from win) n_win, (select count(*) from newl) n_newl, (select count(*) from oldw) n_oldw,
         (select count(*) from ((select * from oldw except select * from newl) union all (select * from newl except select * from oldw)) d) d_latest,
         (select count(*) from cand_old where id in (select id from win)) n_cold_in, (select count(*) from cand_new) n_cnew,
         (select count(*) from (((select * from cand_old where id in (select id from win)) except select * from cand_new)
                                union all (select * from cand_new except (select * from cand_old where id in (select id from win)))) d) d_cand,
         (select count(*) from cand_old where id not in (select id from win)) n_cold_out,
         (select count(*) filter (where kind = 0) from cand_new) n_resumed
    into x;
  if x.d_latest <> 0 or x.n_newl <> x.n_oldw then
    raise exception 's2219 (E): the latest outcome differs for % receipts inside the window (view % rows, new %)', x.d_latest, x.n_oldw, x.n_newl; end if;
  if x.d_cand <> 0 or x.n_cold_in <> x.n_cnew then
    raise exception 's2219 (E): the candidates inside the window differ (% differences; view %, new %)', x.d_cand, x.n_cold_in, x.n_cnew; end if;
  perform set_config('s2219.e', format('%s receipts in the %s-day window, %s with outcomes, latest outcome equal for all; candidates equal: %s (%s resumed); outside the window, no longer read: %s; read in %s s',
    x.n_win, v_days, x.n_newl, x.n_cnew, x.n_resumed, x.n_cold_out, round(extract(epoch from clock_timestamp() - t)::numeric, 1)), true);
end $e$;

set local statement_timeout = '30s';  -- fixed: (T) the new read alone
do $t$
declare
  v_days int := security.pipeline_num_v1('validator.lookback_days', 14)::int;
  v_minutes int := security.pipeline_num_v1('validator.recheck_minutes', 60)::int;
  v_limit int := least(security.pipeline_num_v1('validator.recheck_batch', 200)::int, security.pipeline_num_v1('validator.batch_size_max', 2000)::int);
  v_cons_left int := security.pipeline_num_v1('validator.consumer_readbacks_per_run', 40)::int;
  v_ids bigint[]; t timestamptz := clock_timestamp(); v_secs numeric;
begin
  with win as materialized (
    select e.id from pipeline.admin_control_events e where e.created_at >= now() - make_interval(days => v_days)
  ), latest as materialized (
    select w.id receipt_event_id, l.state, l.reason, l.validated_at
      from win w cross join lateral (select o.state, o.reason, o.validated_at from pipeline.pilot_write_outcomes o
                                      where o.receipt_event_id = w.id order by o.id desc limit 1) l
  ), resumed as materialized (
    select l.receipt_event_id id, l.validated_at from latest l join pipeline.admin_control_events e on e.id = l.receipt_event_id
     cross join lateral (select case when pg_input_is_valid(e.detail->>'course_id', 'uuid') then (e.detail->>'course_id')::uuid end id) scope
     where l.state = 'cannot_validate' and l.reason in ('consumer_not_showing', 'refresh_not_acknowledged') and l.validated_at < now() - make_interval(mins => v_minutes)
       and exists (select from pipeline.recovery_actions a where a.rule_key = 'validator_consumer_stale_refresh' and a.action = 'request_refresh'
                    and a.scope_key = scope.id::text and a.at >= e.created_at)
       and exists (select from pipeline.refresh_revisions r where r.course_id = scope.id and r.projection_contract = 'courses'
                    and r.state = 'acknowledged' and r.acknowledged_at > l.validated_at)
     order by l.validated_at, l.receipt_event_id limit least(v_limit, greatest(v_cons_left, 0))
  ), ordinary as (
    select l.receipt_event_id id, l.validated_at from latest l
     where (l.state = 'invalid' or (l.state = 'cannot_validate' and l.reason = 'validator_error')) and l.validated_at < now() - make_interval(mins => v_minutes)
     order by l.receipt_event_id desc limit greatest(v_limit - (select count(*) from resumed), 0)
  )
  select coalesce(array_agg(w.id order by w.priority, w.validated_at, w.id desc), '{}'::bigint[]) into v_ids
    from (select id, validated_at, 0 priority from resumed union all select id, null::timestamptz, 1 from ordinary) w;
  v_secs := extract(epoch from clock_timestamp() - t);
  if v_secs >= 10 then raise exception 's2219 (T): the candidate read took % s', round(v_secs, 2); end if;
  perform set_config('s2219.t', format('%s candidates for a full run of %s in %s s', coalesce(array_length(v_ids, 1), 0), v_limit, round(v_secs, 2)), true);
end $t$;

set local statement_timeout = '120s';  -- fixed: the cron job's statement limit (job validator-recheck failed at 120 s); the firing's end is 120 - 30 = 90 s
do $a$
declare r jsonb;
begin
  update pipeline.platform_toolset_settings set value = to_jsonb(3) where toolset_key = 'pipeline' and key = 'validator_jobs.runs_per_tick';
  update pipeline.platform_toolset_settings set value = to_jsonb(20) where toolset_key = 'pipeline' and key = 'validator_jobs.receipts_per_run_max';
  r := security.pilot_write_validator_tick_v1('recheck');
  perform set_config('s2219.tick', r::text, true);
end $a$;

set local statement_timeout = '20s';  -- fixed: the checks
do $c$
declare a jsonb := current_setting('s2219.tick')::jsonb; v_out text; v_saved int;
begin
  if not exists (select 1 from pipeline.pilot_write_validator_qualifications q where q.validator_md5 = security.pilot_write_validator_md5_v1() and q.verdict = 'pass') then
    raise exception 's2219 (C): the current qualification no longer counts'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from '1c92e4add6b3bc266114261881856a20' then
    raise exception 's2219 (C): the validator md5 is not 1c92e4ad'; end if;
  if to_regclass('pipeline.pilot_write_outcomes_latest_v1') is null then raise exception 's2219 (C): the view is gone'; end if;
  if (a->>'ok')::boolean is not true or jsonb_array_length(a->'runs') < 1 or a->>'stopped_for' = 'statement_limit'
     or exists (select 1 from jsonb_array_elements(a->'runs') x where (x->>'ok')::boolean is not true or x->>'code' = 'STATEMENT_LIMIT')
     or (a->>'elapsed_ms')::numeric >= 90000 then
    raise exception 's2219 (A): % | E %, T %', a, current_setting('s2219.e'), current_setting('s2219.t'); end if;
  select count(*) into v_saved from pipeline.pilot_write_outcomes o
   where o.run_id in (select (x->>'run')::bigint from jsonb_array_elements(a->'runs') x where x->>'run' is not null);
  select format('E %s; T %s; A %s runs: %s s, firing %s s, %s, outcomes saved %s; C md5 1c92e4ad, qualification counts, view kept',
           current_setting('s2219.e'), current_setting('s2219.t'), jsonb_array_length(a->'runs'),
           (select string_agg(format('%s (%s of %s)', x->>'seconds', coalesce(x->>'validated', '0'), x->>'limit'), ', ' order by o) from jsonb_array_elements(a->'runs') with ordinality e(x, o)),
           round((a->>'elapsed_ms')::numeric / 1000, 1), coalesce(a->>'stopped_for', 'nothing left or all runs'), v_saved) into v_out;
  raise exception 'CF-DBTEST-PASSED s2219: %', v_out;
end $c$;
