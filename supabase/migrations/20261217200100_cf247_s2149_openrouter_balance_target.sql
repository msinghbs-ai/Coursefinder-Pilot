-- CF-247 s2149 Engine-UniFinderRoute (part 1): the OpenRouter balance is read again, through the dispatcher (COORD-S1 release 126 item 2, P0,
-- Platform Admin 22 Dec 2026 05:37: "Unfinder should use openrouter key and validated models for tasks").
--   * Fault (live 22 Dec 2026 06:20 AEDT): cron job 157 openrouter-balance is switched off (last run 2 Dec 23:30 UTC); the newest balance reading
--     is 4 Dec 09:00 UTC, so security.ai_route_v1 holds every OpenRouter route balance_stale past openrouter.balance_max_age_minutes (90), and
--     engine_pilot (UniFinder) could not route even once its model is qualified.
--   * Fix: the same command on the same schedule, byte for byte, as rollup target openrouter-balance (no new cron job; the legacy row stays off).
--     It is a $0 read of the account's own balance through the coverage-sweep worker; it switches no route on and qualifies no model.
-- No catalogue value. G3 untouched. Nothing dropped or deleted. G1: the job is already catalogued (automation_catalogue openrouter-balance).
-- Replaces: cron job 157 openrouter-balance (off since 2 Dec 2026) by the dispatcher target of the same name and command
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2149-openrouter-balance-target-contract.spec.mjs.

set local lock_timeout = '10s';  -- fixed: lock wait for the dispatcher's target table

insert into pipeline.rollup_targets (target_code, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, note, max_age)
values ('openrouter-balance', $c$select pipeline.svc_pilot_submit_nonce('coverage-sweep', '{"mode":"openrouter_balance"}'::jsonb)$c$,
        md5($c$select pipeline.svc_pilot_submit_nonce('coverage-sweep', '{"mode":"openrouter_balance"}'::jsonb)$c$), '*/15 * * * *', 'A', 8, true, 'live', 3000,
        'CF-247 s2149 (release 126 item 2): the OpenRouter balance reading for every AI route (ai_route_v1 balance_stale); cron 157 stays off.', '00:45:00')
on conflict (target_code) do nothing;

update pipeline.component_register set note = 'CF-247 s2149: read by rollup target openrouter-balance (dispatcher); cron 157 stays off', updated_at = now()
 where kind = 'job' and name = 'openrouter-balance';

-- read-back
do $rb$
declare v jsonb;
begin
  select to_jsonb(t) into v from pipeline.rollup_targets t where t.target_code = 'openrouter-balance';
  if v is null or (v ->> 'enabled')::boolean is not true
     or v ->> 'call_sql' <> (select command from cron.job where jobname = 'openrouter-balance') then
    raise exception 's2149 read-back: the target is missing, off or not byte for byte the legacy command: %', v; end if;
  if (select count(*) from cron.job where jobname = 'openrouter-balance' and active) <> 0 then raise exception 's2149 read-back: the legacy cron job is on as well'; end if;
end $rb$;
