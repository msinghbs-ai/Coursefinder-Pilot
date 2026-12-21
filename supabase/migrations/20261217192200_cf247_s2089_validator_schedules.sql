-- CF-247 s2089 validator schedules (COORD-S1 release 86 §2, option (b), 20 Dec 2026; v7.4.3 runtime inventory). On-demand runs validate their
-- own writes in their validate step, so the standing rescans slow down: validator-batch hourly (was every 15 minutes) and validator-recheck
-- daily (was hourly). Schedules only (G2); job commands, validator functions, validator.* settings and the qualified md5 are unchanged; no
-- requalification. The catalogue descriptions follow.
-- G3 untouched. Nothing dropped or deleted. Spend: none.
-- Replaces: the 15-minute validator-batch and hourly validator-recheck schedules
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2089-validator-schedules-contract.spec.mjs. Read-back in the migration.

set local lock_timeout = '10s';  -- fixed: lock wait for the cron rows

do $pre$
begin
  if (select schedule from cron.job where jobname = 'validator-batch') is distinct from '7,22,37,52 * * * *'
     or (select schedule from cron.job where jobname = 'validator-recheck') is distinct from '41 * * * *' then
    raise exception 's2089 pre-check: a validator schedule is not the one recorded in the inventory'; end if;
end $pre$;

select cron.alter_job(j.jobid, schedule := '7 * * * *') from cron.job j where j.jobname = 'validator-batch';
select cron.alter_job(j.jobid, schedule := '41 3 * * *') from cron.job j where j.jobname = 'validator-recheck';

update pipeline.automation_catalogue set description = replace(description, 'Every 15 minutes: validates new pilot write receipts', 'Hourly: validates new pilot write receipts')
 where jobname = 'validator-batch';
update pipeline.automation_catalogue set description = replace(description, 'Hourly: revalidates invalid outcomes', 'Daily: revalidates invalid outcomes')
 where jobname = 'validator-recheck';

do $rb$
begin
  if (select schedule from cron.job where jobname = 'validator-batch') <> '7 * * * *'
     or (select schedule from cron.job where jobname = 'validator-recheck') <> '41 3 * * *' then
    raise exception 's2089 read-back: validator schedules not set'; end if;
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then
    raise exception 's2089 read-back: the validator md5 changed'; end if;
end $rb$;
