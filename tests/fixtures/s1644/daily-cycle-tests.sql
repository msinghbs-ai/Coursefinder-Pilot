-- CF-247 s1644 executed cases. Runs only inside a rolled-back rehearsal after 20261213094000. No cycle is started, admitted or stepped here: the
-- tick runs only with the switch off, or with an ended daily cycle dated today (nothing to move, and "started today" stops a start). The inserted
-- row, settings changes and relay roll back with the transaction.
create temp table s1644_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare d jsonb; t jsonb; expected int; fake uuid := gen_random_uuid(); n0 int; n1 int; n2 int;
begin
  select count(*) into expected from pipeline.mapping_module_state f join pipeline.mapping_module_state i on i.provider_id = f.provider_id and i.module = 'intakes'
   where f.module = 'fees' and f.active_version is not null and f.active_version = i.active_version
     and not exists (select 1 from pipeline.mdg_cycles y where y.state in ('reading', 'admitted', 'held') and f.provider_id = any (y.provider_ids));
  -- 1 off by default: due is false; the candidates are the universities with an active mapping in no open cycle
  d := security.mdg_daily_cycle_due_v1();
  insert into s1644_t values (1, 'switch off by default: not due; candidates = active-mapping universities in no open cycle',
    not (d->>'on')::boolean and not (d->>'due')::boolean and jsonb_array_length(d->'candidates') = least(expected, 60), d);
  -- 2 the tick does nothing with the switch off
  t := security.mdg_daily_cycle_tick_v1();
  insert into s1644_t values (2, 'tick with the switch off does nothing', coalesce((t->>'off')::boolean, false), t);
  -- 3 with the switch on: due from the start hour, not before it
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'mdg.daily_cycle_on';
  update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'mdg.daily_cycle_hour';
  d := security.mdg_daily_cycle_due_v1();
  update pipeline.platform_toolset_settings set value = to_jsonb(23) where toolset_key = 'pipeline' and key = 'mdg.daily_cycle_hour';
  insert into s1644_t values (3, 'switch on: due from the start hour (hour 0) when there are candidates and a 12-hex build; not before the hour (23, unless it is 23:xx now)',
    (d->>'due')::boolean = (expected > 0) and d->>'build' ~ '^[0-9a-f]{12}$'
    and ((security.mdg_daily_cycle_due_v1()->>'due')::boolean = false or extract(hour from now() at time zone 'Australia/Melbourne') = 23),
    jsonb_build_object('at_hour_0', d, 'at_hour_23', security.mdg_daily_cycle_due_v1()->'due'));
  -- 4 a daily cycle already started today: not due again
  update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'mdg.daily_cycle_hour';
  insert into pipeline.mdg_cycles (id, country_id, provider_ids, reader_version, state, report, requested_by, reason, ended_at)
  values (fake, (select c.id from ref.countries c where c.iso_alpha2 = 'AU'), '{}'::uuid[], 'fields-v1@000000000000', 'ended', '{}'::jsonb, 'mdg-daily-cycle', 's1644 rolled-back test', now());
  d := security.mdg_daily_cycle_due_v1();
  insert into s1644_t values (4, 'a daily cycle started today: started_today true, not due', (d->>'started_today')::boolean and not (d->>'due')::boolean, d);
  -- 5 the tick reports a daily cycle''s state to COORD once (C23), and starts nothing
  select count(*) into n0 from pipeline.mdg_cycles;
  select count(*) into n1 from pipeline.chat_relays where from_code = 'CYCLE';
  t := security.mdg_daily_cycle_tick_v1();
  t := security.mdg_daily_cycle_tick_v1();
  select count(*) into n2 from pipeline.chat_relays where from_code = 'CYCLE';
  insert into s1644_t values (5, 'tick reports the ended daily cycle to COORD once (two runs, one relay) and starts nothing',
    n2 = n1 + 1 and (select count(*) from pipeline.mdg_cycles) = n0 and (select report->>'relayed_state' from pipeline.mdg_cycles where id = fake) = 'ended'
    and exists (select 1 from pipeline.chat_relays where from_code = 'CYCLE' and to_code = 'COORD' and type = 'C23 report' and body like '%daily cycle ' || fake || ' is ended%'),
    jsonb_build_object('relays_before', n1, 'relays_after', n2, 'tick', t));
  -- 6 job catalogued and scheduled; md5s
  insert into s1644_t values (6, 'mdg-daily-cycle catalogued and scheduled every 15 minutes; md5', exists (select 1 from pipeline.automation_catalogue where jobname = 'mdg-daily-cycle')
    and exists (select 1 from cron.job where jobname = 'mdg-daily-cycle' and schedule = '*/15 * * * *' and active),
    jsonb_build_object('due', md5(pg_get_functiondef('security.mdg_daily_cycle_due_v1()'::regprocedure)), 'tick', md5(pg_get_functiondef('security.mdg_daily_cycle_tick_v1()'::regprocedure)),
                       'cron_active', (select count(*) from cron.job where active)));
end $t$;
