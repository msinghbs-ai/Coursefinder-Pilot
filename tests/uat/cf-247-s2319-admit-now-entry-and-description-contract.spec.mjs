// Guards: CF-247 s2319 AdmitNow-EntryAndDescription (COORD-S1 release 513 section 1): Admit now takes entry_wording and description for named courses, each course through the existing writer by itself; entry wording asks once, by name, for the signed readings its courses lack; nothing ends without a reason.
// Source contract on the migration and the edge function (no database). The rolled-back database proof is supabase/tests/s2319_admit_now_entry_and_description.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2319_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const step = bodyOf('admit_now_named_step_v1'), wording = bodyOf('admit_now_entry_wording_v1')
const t = fs.readFileSync('supabase/tests/s2319_admit_now_entry_and_description.sql', 'utf8')
const { opsRead } = await import(pathToFileURL('supabase/functions/ondemand-reader-callback/ops-read.ts').href)

test('exact replacements on the live definitions; nothing dropped, scheduled or set; no table of values is written', () => {
  for (const m of ['e14db8c571da23fb01ffcad529367c9e', '14284463bf34a7774e69652f284b8d53', '46c76d7557448d8315047f05f712be19', 'f1e4fc784fd41563bb7f87451a3c643a', 'a8692ca28860f5916c2f245ab25a72ef']) expect(sql).toContain(m)
  expect(sql.match(/is not found exactly once'/g)).toHaveLength(2)
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)/i)
  expect([...new Set([...code.matchAll(/\b(?:insert\s+into|update)\s+((?:pipeline|catalogue|ref|search|api)\.\w+)/gi)].map((m) => m[1]))]).toEqual(['pipeline.component_register'])
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('both fields are run only when named, for named courses only, after english', () => {
  expect(sql).toContain("$b$'aer', 'english', 'entry_wording', 'description'];$b$")
  expect(sql).toContain("('entry_wording' = any (v_fields) or 'description' = any (v_fields)) and v_scope <> 'courses' then raise exception")
  expect(step).toContain("'_NEEDS_NAMED_COURSES'")
})

test('each course goes through the existing writer by itself, and every outcome is counted under its own name', () => {
  expect(step).toContain('security.admit_now_entry_clause_v1(array[v_ids[v_at]], v_reason)'); expect(step).toContain('security.admit_now_description_v1(array[v_ids[v_at]], v_reason)')
  expect(step).toContain("coalesce(r #>> '{rows,0,outcome}', 'NO_ANSWER')")
  expect(step).toContain('else v := security.admit_now_hold_v1(v, v_why); end if;')
  expect(step).toContain("p_field || '_outcomes'")
  for (const w of ['catalogue.', 'layer4_', 'admin_control_events']) expect(step + wording).not.toContain(w)
})

test('entry wording asks for the missing readings of its own courses, once, and waits; an unread course is held, not skipped', () => {
  expect(wording).toContain("p.reason = 'NO_SIGNED_READING'")
  expect(wording.match(/svc_pilot_submit_nonce\(/g)).toHaveLength(1)
  expect(wording).toContain("'subjects', to_jsonb(v_need)")
  expect(wording).toContain('v_tries < v_checks')
  expect(wording).toContain("v_due < (v_ask->>'due')::integer")
})

test('a bound page without a stored copy is held by name', () => { expect(sql).toContain("when pg.stands is null then 'NO_BOUND_PAGE'") })

test('ops_read: named subjects go to the named list, none named keeps the old call, and a wrong list is refused before anything is asked', async () => {
  const id = '00000000-0000-4000-8000-00000000000', env = (k) => (k === 'READER_BURST_URL' ? 'https://gateway.invalid' : 'k'.repeat(40))
  const run = async (more) => { const calls = []; const r = await opsRead({ rpc: async (fn, a) => { calls.push([fn, a]); return { data: { build: 'b', due: 0, requests: [] }, error: null } }, env, body: { action: 'ops_read', operation: 'entry_clause', provider_id: id + '1', limit: 5, ...more } }); return { r, calls } }
  const plain = await run({}), named = await run({ subjects: [id + '2'] })
  expect(plain.calls).toEqual([['svc_untether_op_requests_v1', { p_operation: 'entry_clause', p_provider: id + '1', p_limit: 5 }]])
  expect(named.calls).toEqual([['svc_untether_op_requests_v2', { p_operation: 'entry_clause', p_provider: id + '1', p_limit: 5, p_subjects: [id + '2'] }]])
  for (const subjects of [[], 'x', ['x'], null, Array(201).fill(id + '2')]) { const b = await run({ subjects }); expect(b.r).toMatchObject({ status: 400, body: { ok: false, error: 'BAD_SUBJECTS' } }); expect(b.calls).toHaveLength(0) }
})

test('the database proof covers every part', () => { for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', '(F)', 'CF-DBTEST-PASSED s2319']) expect(t).toContain(k) })
