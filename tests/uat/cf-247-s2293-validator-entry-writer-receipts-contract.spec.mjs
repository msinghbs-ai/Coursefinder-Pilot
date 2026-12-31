// Guards: CF-247 s2293 Validator-EntryWriterReceipts (COORD-S1 releases 465 §2, 471 §1): the receipts of the course's own rank, of a course page's country rows and of the entry clause are judged by the write validator and shown in the trace; no check is lowered; another writer's row in the university's entry table still needs that table's own proof
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2293_validator_entry_writer_receipts.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2293_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const t = fs.readFileSync('supabase/tests/s2293_validator_entry_writer_receipts.sql', 'utf8')
const edits = [...sql.matchAll(/\((\d), 'security\.(\w+)\([^']*\)', \$a\$([\s\S]*?)\$a\$,\s*\$b\$([\s\S]*?)\$b\$\)/g)].map((m) => ({ n: +m[1], fn: m[2], a: m[3], b: m[4] }))

test('nine exact replacements on the live definitions, each found once; nothing dropped, scheduled, set or admitted', () => {
  expect(edits.map((e) => e.n)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9])
  expect(sql).toContain("is not found exactly once'")
  expect(sql).toContain('is not the live definition this change replaces')
  const writes = [...new Set([...code.matchAll(/\b(?:insert\s+into|update|delete\s+from)\s+((?:pipeline|catalogue|ref|search|api)\.\w+)/gi)].map((m) => m[1]))].sort()
  expect(writes).toEqual(['pipeline.component_register', 'pipeline.pilot_write_validator_targets'])
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)|create or replace function (public|api)\./i)
})

test('each writer keeps what it writes and signs the shared contract with its own name', () => {
  for (const [n, w] of [[6, 'admit_now_course_rank_v1'], [7, 'admit_now_country_rows_v1'], [8, 'course_entry_clause_submit_v1']]) {
    const e = edits.find((x) => x.n === n)
    expect(e.fn).toBe(w)
    expect(e.a).toBe(`jsonb_build_object('contract', '${w}', 'table'`)
    expect(e.b).toContain(`'contract', 'pilot_write_v1', 'by', '${w}'`)
  }
})

test('the quote proof covers only registered actions; the university table keeps its own proof for every other writer', () => {
  const at = (n) => edits.find((e) => e.n === n)
  expect(at(3).b).toContain('elsif e.action = any (t.quote_proof_actions) then')
  expect(at(4).b).toContain('(e.action = any (t.quote_proof_actions)) is not true')
  expect(at(5).b).toContain("elsif v_state is null and t.table_name='catalogue.provider_entry_matrix' then")
  expect(at(5).b).toContain("v_reason := 'course_differs'")
  expect(at(5).b).toContain("v_reason := 'consumer_not_showing'")
  expect(code).toContain("quote_proof_actions || array['course_rank_admit', 'course_entry_clause_submit']")
  expect(code).toContain("array['course_country_row_insert']")
})

test('the qualification is its own step after the merge, not part of the file', () => {
  expect(sql).toContain("select security.pilot_write_validator_run_v1('qualify');")
  expect(code).not.toContain('pilot_write_validator_run_v1')
})

test('the live test holds an unqualified validator, writes one of each, finds nine faults and takes one back', () => {
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', '(F)', "'NOT_QUALIFIED'", "array['copy', 'quote', 'course']", 's2293_another_writer', 'course_entry_row_withdraw_v1', 'CF-DBTEST-PASSED s2293']) expect(t).toContain(k)
})
