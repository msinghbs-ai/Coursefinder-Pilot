// Guards: CF-247 s2326 Cycle-UpdateAllFields, steps 4 and 5 (UPDATE-CYCLE-V743.md section 5 piece 4): due fields run through Admit now, no second reader or writer; one outcome for each due field; ships off.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2326_cycle_read_and_compare.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2326_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const start = bodyOf('cycle_update_start_v1'), step = bodyOf('cycle_replace_step_v1'), compare = bodyOf('cycle_compare_v1')
const t = fs.readFileSync('supabase/tests/s2326_cycle_read_and_compare.sql', 'utf8')

test('ships off, with no schedule, and exact replacements on the live definitions', () => {
  expect(sql).toContain("'cycle.update_on', 'Update cycle: on'"); expect(sql).toContain("'number', '0'::jsonb, 0, 1, 'switch'")
  expect(start).toContain("security.pipeline_num_v1('cycle.update_on', 0) < 1 then raise exception 'OFF")
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)/i)
  for (const m of ['a54b2be024aea64181922e9dd01597b2', '4cfa7a36bacec2a3cbfa0d187a1adbd3', 'c83a3b182bdbd15d4b33de6901d4fc1f']) expect(sql).toContain(m)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('no second engine: it writes no value itself, only its own outcomes and the unit it made', () => {
  const writes = new Set([start, step, compare].flatMap((b) => [...b.matchAll(/\b(?:insert\s+into|update)\s+((?:pipeline|catalogue|ref|search|api|scholarship)\.\w+)/gi)].map((m) => m[1])))
  expect([...writes].sort()).toEqual(['pipeline.admit_now_units', 'pipeline.cycle_outcomes'])
  expect(start).toContain('security.admit_now_enqueue_v1('); expect(start).toContain('security.scholarship_next_round_v1('); expect(start).toContain('security.scholarship_close_named_v1(')
  expect(step).toContain('security.admit_now_english_replace_v1('); expect(step).toContain('security.admit_now_entry_replace_v1(')
})

test('the live value is kept before anything runs; a busy university starts nothing; a bad line is refused by name', () => {
  expect(start.indexOf('insert into pipeline.cycle_outcomes')).toBeLessThan(start.indexOf('security.admit_now_enqueue_v1('))
  expect(start.indexOf("'BUSY'")).toBeLessThan(start.indexOf('insert into pipeline.cycle_outcomes')); expect(start).toContain("'refused', v_refused")
})

test('a missing reading is asked for once: the later looks are previews', () => {
  expect(step).toContain('security.admit_now_entry_replace_v1(v_asked[1:v_max], v_reason, true)'); expect(step).toContain("'waiting'"); expect(step).toContain('v_tries < v_checks')
})

test('one outcome for each due field, never without a reason when it is held', () => {
  expect(sql).toContain("check (outcome in ('SAME', 'CHANGED', 'NEW_YEAR', 'FIRST', 'LOST', 'GONE', 'HELD'))"); expect(sql).toContain('unique (run_id, entity, entity_id, field)')
  for (const w of ['SAME', 'CHANGED', 'NEW_YEAR', 'FIRST', 'LOST', 'GONE', 'HELD', 'NO_REASON_RECORDED_FOR_THIS_COURSE', 'STEP_FAILED']) expect(compare).toContain(w)
  expect(compare).not.toContain('step counts'); expect(sql).toContain("case when u.detail ? 'cycle' then 1 else greatest(p_batch, 1) end"); expect(sql).toContain('security.cycle_step_reason_v1(r)')
})

test('the outcomes are closed to everyone but the service, and the proof rolls back', () => {
  expect(sql).toContain('alter table pipeline.cycle_outcomes enable row level security'); expect(sql).toContain('revoke all on pipeline.cycle_outcomes from public, anon, authenticated')
  expect(t).toContain("raise exception 'CF-DBTEST-PASSED s2326 main: ")
})
