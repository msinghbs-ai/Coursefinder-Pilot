// Guards: CF-247 s2366 UpdateCycle-DailyStart (approved by the Platform Admin by name, 31 Dec 2026 02:19; UPDATE-CYCLE-V743.md section 6): one daily start for the listed universities, built off, and no way round the
// update cycle's own steps, switches and limits.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const dir = 'supabase/migrations/', sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2366_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const proof = fs.readFileSync('supabase/tests/s2366_update_cycle_daily_start.sql', 'utf8')
const tick = code.slice(code.indexOf('create function security.cycle_daily_tick_v1'), code.indexOf('comment on function security.cycle_daily_tick_v1'))

test('built off: its own switch, an empty list and the update cycle\'s switch; each a setting with its range', () => {
  expect(code).toMatch(/'cycle\.daily_on'[^\n]*'number', '0', 0, 1/); expect(code).toMatch(/'cycle\.daily_universities'[^\n]*'list', '\[\]'/); expect(code).toMatch(/'cycle\.daily_hour'[^\n]*0, 23, 'hour'/)
  expect(tick).toContain("if security.pipeline_num_v1('cycle.daily_on', 0) < 1 or security.pipeline_num_v1('cycle.update_on', 0) < 1 then return jsonb_build_object('on', false); end if;")
  expect(code).toContain("if security.cycle_daily_tick_v1() is distinct from '{\"on\": false}'::jsonb then raise exception")
})

test('it only calls the update cycle\'s own steps: it asks no site, reads no page and writes no catalogue row', () => {
  for (const f of ['security.cycle_look_start_v1(x.id, null, null, null, c_reason)', 'security.cycle_look_step_v1(r.id)', 'security.cycle_hand_over_v1(h)']) expect(tick).toContain(f)
  expect(tick).not.toMatch(/net\.http|ondemand_page_capture|admit_now_|catalogue\.|\bupdate\s+\w+\./i); expect(tick.match(/insert into [\w.]+/g)).toEqual(['insert into pipeline.admin_control_events'])
})

test('once a day in Melbourne time; one university\'s fault stops only that one', () => {
  expect(tick).toContain("(r.created_at at time zone 'Australia/Melbourne')::date < v_now::date"); expect(tick.match(/exception when others then v_why/g)).toHaveLength(2); expect(tick).toContain('pg_try_advisory_xact_lock')
})

test('a target of the platform\'s scheduler, catalogued; no cron job, no number in the command', () => {
  expect(code).toMatch(/insert into pipeline\.rollup_targets[\s\S]*'update-cycle-daily', null, 'select security\.cycle_daily_tick_v1\(\)', md5\('select security\.cycle_daily_tick_v1\(\)'\)/)
  expect(code).toMatch(/insert into pipeline\.automation_catalogue[\s\S]*\('update-cycle-daily',/); expect(code).not.toMatch(/cron\.(schedule|alter_job|unschedule)/)
})

test('closed to callers without a role, nothing dropped, no university or address; every step has its proof', () => {
  expect(code).toContain('revoke all on function security.cycle_daily_tick_v1(), security.cycle_run_report_v1(uuid) from public, anon, authenticated;')
  expect(code).not.toMatch(/\bdrop\s|\bdelete\s+from\b|\btruncate\b|create\s+temp|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-/i); expect(sql).toMatch(/^-- Replaces: nothing$/m); expect(sql).toMatch(/^-- Retires: nothing$/m)
  for (const w of ['(A) it starts before its hour', '(B) a second start', '(C) the busy university', '(D) not every course has its answer', '(E) no second start', 'CF-DBTEST-PASSED s2366']) expect(proof).toContain(w)
})
