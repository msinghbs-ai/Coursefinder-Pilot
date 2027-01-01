// Guards: CF-247 s2386 ReaderGate-EnglishField (COORD-S1 release 682): the reader's gate admits every rule field that a stored-answer operation is asked under, and its limits stay as they were
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'

const sql = readFileSync('supabase/migrations/20261217231099_cf247_s2386_reader_gate_english_field.sql', 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')

test('one name joins the list of fields; nothing else of the gate changes', () => {
  expect(code).toContain("is distinct from 'e1e36ab99dd48521ad996060c16de652'")
  expect(code).toContain("$a$'intakes', 'ondemand'];$a$")
  expect(code).toContain("$b$'intakes', 'ondemand', 'english'];$b$")
  expect(code).toContain('more than the one name changed')
  expect(code).not.toMatch(/\b(drop|truncate|delete|insert into|update|grant|revoke|cron\.)\b/i)
})

test('the reading still asks the gate under its own field, and stops when it is refused', () => {
  const op = readFileSync('supabase/functions/ondemand-reader-callback/ops-read.ts', 'utf8')
  expect(op).toContain('p_action: "gate", p_args: { evidence_id: readable[0].evidence_id, route: readable[0].field }')
  expect(op).toContain('error: "GATE:" + String(g.data?.held || "refused")')
})
