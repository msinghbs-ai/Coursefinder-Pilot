-- CF-247 s2087 a held cycle's burst ends with it (COORD-S1 release 84), rolled back. Fixture cycles and bursts on one university with no open
-- cycle (chosen at run time):
--   A. ended cycle, its burst draining past max_until            -> burst steady, end_reason max_minutes
--   B. held cycle (young, kept held), its burst past max_until    -> burst steady (a held cycle is not running)
--   C. reading cycle, its burst past max_until                    -> burst still draining (a running cycle steps its own burst)
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_pid uuid; v_cty uuid; a uuid; b uuid; c uuid; ba uuid; bb uuid; bc uuid; v jsonb;
begin
  select p.id into v_pid from catalogue.providers p
   where not exists (select 1 from pipeline.mdg_cycles x where p.id = any (x.provider_ids) and x.state <> 'ended')
     and not exists (select 1 from pipeline.mdg_bursts x where p.id = any (x.provider_ids) and x.state = 'draining')
     and exists (select 1 from pipeline.mdg_cycles x where p.id = any (x.provider_ids))
   order by p.id limit 1;
  if v_pid is null then raise exception 'test setup: no university with an ended cycle and none open'; end if;
  select x.country_id into v_cty from pipeline.mdg_cycles x where v_pid = any (x.provider_ids) order by x.started_at desc limit 1;

  insert into pipeline.mdg_cycles (country_id, provider_ids, state, report, reason, started_at, ended_at)
  values (v_cty, array[v_pid], 'ended', jsonb_build_object('stop', 'HELD:INCOMPLETE_RECEIPT (s2087 test A)'), 's2087 test A', now() - interval '3 days', now()) returning id into a;
  insert into pipeline.mdg_cycles (country_id, provider_ids, state, report, reason, started_at)
  values (v_cty, array[v_pid], 'held', jsonb_build_object('stop', 'HELD:NO_READ_RESULT (s2087 test B)'), 's2087 test B', now() - interval '5 minutes') returning id into b;
  insert into pipeline.mdg_cycles (country_id, provider_ids, state, reason, started_at)
  values (v_cty, array[v_pid], 'reading', 's2087 test C', now() - interval '3 days') returning id into c;

  insert into pipeline.mdg_bursts (domain, country_id, state, watermark, cohort_size, started_at, max_until, requested_by, provider_ids)
  values ('fees', v_cty, 'draining', now() - interval '3 days', 0, now() - interval '3 days', now() - interval '2 days', 'mdg_cycle:' || a, array[v_pid]) returning id into ba;
  insert into pipeline.mdg_bursts (domain, country_id, state, watermark, cohort_size, started_at, max_until, requested_by, provider_ids)
  values ('intakes', v_cty, 'draining', now() - interval '3 days', 0, now() - interval '3 days', now() - interval '2 days', 'mdg_cycle:' || b, array[v_pid]) returning id into bb;
  insert into pipeline.mdg_bursts (domain, country_id, state, watermark, cohort_size, started_at, max_until, requested_by, provider_ids)
  values ('fees', v_cty, 'draining', now() - interval '3 days', 0, now() - interval '3 days', now() - interval '2 days', 'mdg_cycle:' || c, array[v_pid]) returning id into bc;

  v := security.mdg_held_cycle_close_v1(v_pid);
  if jsonb_array_length(v->'bursts') <> 2 then raise exception 'expected the bursts of A and B stepped, got %', v; end if;
  if (select state from pipeline.mdg_bursts where id = ba) <> 'steady' then raise exception 'A burst still draining'; end if;
  if (select state from pipeline.mdg_bursts where id = bb) <> 'steady' then raise exception 'B burst still draining'; end if;
  if (select state from pipeline.mdg_bursts where id = bc) <> 'draining' then raise exception 'C (running cycle) burst was stepped'; end if;
  if (select state from pipeline.mdg_cycles where id = b) <> 'held' then raise exception 'B (young) cycle was ended'; end if;

  raise exception 'CF-DBTEST-PASSED s2087: bursts of an ended and a held cycle stepped to steady (%, %); a running cycle''s burst left draining',
    (select end_reason from pipeline.mdg_bursts where id = ba), (select end_reason from pipeline.mdg_bursts where id = bb);
end $t$;
