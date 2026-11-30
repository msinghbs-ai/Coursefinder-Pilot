-- CF-247 s1407 (30 Nov 2026, S1-Build; PC-20261130-1636-RESUME "s1402 natural-cycle verification"): a rollup target that has never run keeps its
-- first due minute when a tick defers it.
-- Found live: aer-validation-renew-matrix (s1402, schedule 19 7 * * *, created 00:16 UTC) was due at 07:19 UTC and deferred by the tick budget
-- (rollup_runs: deferred). Every later tick looked for due minutes only from coalesce(last_due_at + 1 minute, the tick itself): with no
-- last_due_at that window is the current minute alone, so the deferred 07:19 was never seen again and the day's matrix renewal did not run. A
-- target that has run before is not affected (its window starts after last_due_at and reaches back rollup.catch_up_minutes).
-- Fix: a target with no last_due_at looks back from when it was registered (created_at), still within rollup.catch_up_minutes, so a deferred first
-- run is taken by the next tick with budget, as any other deferred run is. Nothing else in the tick changes.
-- Replaces: security.rollup_tick_v1 (the first-due window)
-- Retires: nothing
-- Consumer API: no frozen object changes. G1: no job. G2: no operational value (rollup.catch_up_minutes is unchanged).

do $g$ begin
  if md5(pg_get_functiondef('security.rollup_tick_v1()'::regprocedure)) <> '8334604efa9f58c624a16948c715ceec' then
    raise exception 'CF-247 s1407: security.rollup_tick_v1 is not the expected live definition';
  end if;
end $g$;

do $p$
declare d text := pg_get_functiondef('security.rollup_tick_v1()'::regprocedure);
  o text := $o$greatest(coalesce(t.last_due_at + interval '1 minute', v_tick), v_tick - make_interval(mins => v_back))$o$;
  n text := $n$greatest(coalesce(t.last_due_at + interval '1 minute', date_trunc('minute', t.created_at), v_tick), v_tick - make_interval(mins => v_back))$n$;  -- s1407
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'CF-247 s1407: the first-due window does not occur exactly once'; end if;
  execute replace(d, o, n);
end $p$;

comment on procedure security.rollup_tick_v1() is
  'CF-247 rollup scheduler tick (PR 1, s1287, s1290, s1407): runs the due rollup targets in priority order within the tick budget; a deferred run stays due for the next tick, within rollup.catch_up_minutes. s1407: a target that has never run looks back from its registration, so a deferred first run is not lost.';

do $post$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if position('date_trunc(''minute'', t.created_at)' in pg_get_functiondef('security.rollup_tick_v1()'::regprocedure)) = 0 then raise exception 'post-check: the tick lacks the first-due window'; end if;
end $post$;
