-- CF-247 s1666 (S2-Dev-C, 6 Dec 2026; validator lane; G2; s1642): a validator tick stops starting runs before the cron statement time-out.
--   security.pilot_write_validator_tick_v1 makes up to validator_jobs.runs_per_tick runs inside one cron statement, and cron statements time out
--   at two minutes. Each run reads back up to validator.consumer_readbacks_per_run (40) at about 0.6 s. When runs_per_tick went from 3 to 6
--   (event 98516, DEVC-20261206-043 option (b)), the validator-batch ticks of 6 Dec 05:52 and 06:07 ran past the limit, were cancelled and rolled
--   back, and no receipt was judged for 25 minutes.
--   (a) The tick starts another run only while the time spent in this firing is below validator_jobs.tick_seconds_max (new setting, default 75,
--       range 10 to 110 seconds): the last run started still finishes inside the cron limit. The tick reports elapsed_ms and stopped_for
--       ('time_budget' when it stops for time).
--   (b) Every other stop is as before: a refused run (R1, R5), or a run with nothing validated and nothing deferred.
--   Not a validator.* key and pilot_write_validator_tick_v1 is outside the validator md5, so the current qualification still counts.
--   The two-minute limit itself stays where it is (fixed: the cron statement time-out of the platform).
-- Replaces: security.pilot_write_validator_tick_v1 as shipped by s1642 (md5 17c65dae6aab8caf7c48c36a874523fb), in place by exact replacements,
--           each found once (same signature, owner and grants).
-- Retires: ticks that start runs regardless of the time already spent.
-- One new setting. No table, column or job. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_validator_tick_v1(text)'::regprocedure)) <> '17c65dae6aab8caf7c48c36a874523fb' then
    raise exception 'CF247_S1666_PRECHECK: security.pilot_write_validator_tick_v1 is not the s1642 definition';
  end if;
end
$pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'validator_jobs.tick_seconds_max', 'Write validator: time a scheduled firing may spend starting runs',
        'A firing of validator-batch or validator-recheck starts another run only while it has spent less than this. Keep it well below the two-minute cron statement limit so the last run started still finishes.',
        'number', to_jsonb(75), 10, 110, 'seconds', 1103, 'Job sizes',
        'security.pilot_write_validator_tick_v1, jobs validator-batch and validator-recheck (s1666)', 'CF-247 s1666 (DEVC-20261206-046)')
on conflict do nothing;

do $s1666$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('security.pilot_write_validator_tick_v1(text)'::regprocedure);
  o := $o$  v_runs jsonb := '[]'::jsonb; r jsonb; i integer;$o$;
  n := $n$  v_runs jsonb := '[]'::jsonb; r jsonb; i integer;
  v_t0 timestamptz := clock_timestamp(); v_budget numeric := security.pipeline_num_v1('validator_jobs.tick_seconds_max', 75); v_stop text;  -- s1666$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1666: declarations not found once'; end if;
  d := replace(d, o, n);
  o := $o$  for i in 1 .. v_n loop
    r := security.pilot_write_validator_run_v1(p_kind);$o$;
  n := $n$  for i in 1 .. v_n loop
    -- s1666: start another run only while the firing is inside its time budget
    if i > 1 and extract(epoch from (clock_timestamp() - v_t0)) >= v_budget then v_stop := 'time_budget'; exit; end if;
    r := security.pilot_write_validator_run_v1(p_kind);$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1666: loop start not found once'; end if;
  d := replace(d, o, n);
  o := $o$  return jsonb_build_object('ok', true, 'kind', p_kind, 'runs', v_runs);$o$;
  n := $n$  return jsonb_build_object('ok', true, 'kind', p_kind, 'runs', v_runs, 'elapsed_ms', round(extract(epoch from (clock_timestamp() - v_t0)) * 1000), 'stopped_for', v_stop);$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1666: return not found once'; end if;
  d := replace(d, o, n);
  execute d;
end
$s1666$;

revoke all on function security.pilot_write_validator_tick_v1(text) from public, anon, authenticated, service_role;

do $post$
begin
  if pg_get_functiondef('security.pilot_write_validator_tick_v1(text)'::regprocedure) not like '%validator_jobs.tick_seconds_max%' then
    raise exception 'CF247_S1666_POSTCHECK: the tick has no time budget';
  end if;
end
$post$;
