// Guards: CF-247 s1644 (D55, COORD-20261205-150 (1)): the catalogued every-15-minute job mdg-daily-cycle, when the switch mdg.daily_cycle_on is on (off by default), starts one controller cycle a day at mdg.daily_cycle_hour over every university with an active mapping in no open cycle (at most mdg.daily_cycle_max_universities, pinned to cycle.intended_reader_build), admits and steps it through the controller's own functions and stop rules, and reports each state change to COORD (C23); a refused start is reported and not retried that day
// CF-247 s1644. supabase/migrations/20261213094000_cf247_s1644_daily_scheduled_cycle.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213094000_cf247_s1644_daily_scheduled_cycle.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1644/daily-cycle-tests.sql', 'utf8')
const fn = (name) => M.slice(M.indexOf(`create or replace function security.${name}(`), M.indexOf('end $function$;', M.indexOf(`create or replace function security.${name}(`)) + 15)

test('governance: off by default; settings; catalogued job whose command holds no number; nothing dropped', () => {
  expect(M).toMatch(/\('pipeline', 'mdg\.daily_cycle_on', '[^']+', '[^']+',\s+'number', to_jsonb\(0\), 0, 1, 'on\/off'/)
  for (const k of ['mdg.daily_cycle_hour', 'mdg.daily_cycle_max_universities']) expect(M).toContain(`('pipeline', '${k}', `)
  expect(M).toMatch(/^-- Replaces: nothing/m); expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(M).toMatch(/insert into pipeline\.automation_catalogue \(jobname[^)]*\)\s*values \('mdg-daily-cycle'/)
  expect(M).toContain("select cron.schedule('mdg-daily-cycle', '*/15 * * * *', $cmd$select security.mdg_daily_cycle_tick_v1();$cmd$);")
  const code = M.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('due: switch, Melbourne hour, once a day, universities with fees and intakes active at one version in no open cycle, the intended build', () => {
  const d = fn('mdg_daily_cycle_due_v1')
  expect(d).toContain(' STABLE SECURITY DEFINER')
  expect(d).toContain("v_now timestamp := now() at time zone 'Australia/Melbourne';  -- fixed: the platform day")
  expect(d).toMatch(/where f\.module = 'fees' and f\.active_version is not null and f\.active_version = i\.active_version/)
  expect(d).toContain("not exists (select 1 from pipeline.mdg_cycles y where y.state in ('reading', 'admitted', 'held') and f.provider_id = any (y.provider_ids))")
  expect(d).toContain("s.key = 'cycle.intended_reader_build'")
  expect(d).toMatch(/'due', v_on and extract\(hour from v_now\) >= v_hour and not v_today\s+and cardinality\(v_provs\) > 0/)
})

test('tick: only with the switch on; the controller functions do the work; C23 report once per state; a refused start holds no university', () => {
  const t = fn('mdg_daily_cycle_tick_v1')
  expect(t).toContain("if security.pipeline_num_v1('mdg.daily_cycle_on', 0) < 1 then return jsonb_build_object('ok', true, 'off', true); end if;")
  expect(t).toContain("a := case when r.state = 'reading' then security.mdg_cycle_admit_v1(r.id) else security.mdg_cycle_step_v1(r.id) end;")
  expect(t).toContain("v_start := security.mdg_cycle_start_v1(array(select (x #>> '{}')::uuid from jsonb_array_elements(v_due->'candidates') x),")
  expect(t).toContain("'fields-v1@' || (v_due->>'build'), null);")
  expect(t).toContain("perform security.relay_post_v1('CYCLE', 'COORD', ")
  expect(t).toContain("coalesce(y.report->>'relayed_state', '') <> y.state")
  expect(t).toMatch(/'fields-v1@' \|\| \(v_due->>'build'\), 'ended', '\{\}'::jsonb, '\{\}'::jsonb, '\[\]'::jsonb, jsonb_build_object\('stop', 'START_REFUSED: '/)
})

test('executed cases kept for the rolled-back rehearsal (no cycle started, admitted or stepped)', () => {
  expect(CASES).toMatch(/^-- CF-247 s1644 executed cases\. Runs only inside a rolled-back rehearsal/)
  expect(CASES).not.toMatch(/mdg_cycle_(start|admit|step)_v1\(/)
  for (const s of ["'mdg.daily_cycle_on'", 'started_today', "from_code = 'CYCLE'", "schedule = '*/15 * * * *'"]) expect(CASES).toContain(s)
})
