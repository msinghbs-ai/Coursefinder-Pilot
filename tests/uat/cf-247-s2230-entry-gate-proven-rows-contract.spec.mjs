// Guards: CF-247 s2230 EntryGate-ProvenRowsGoLive (COORD-S1 releases 354 §2, 380 §3 and 385 §4 (the screens name the gaps); Platform Admin 26 Dec 2026 decision 9): a printed row the reader dropped, and a country left with no row, stay on the entry-matrix gate's result as named gaps and are recorded with the machine's decision, but no longer hold the rows that pass; every full stop (read not finished, not the current copy, the reader's completeness verdict, rows changed, a course not linked, one identity twice) and every row rule stay as they were.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2230_entry_gate_proven_rows.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217229820_cf247_s2230_entry_gate_proven_rows_go_live.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2230_entry_gate_proven_rows.sql', 'utf8')
const part = (name) => { const i = body.indexOf(`CREATE OR REPLACE FUNCTION security.${name}(`); return i < 0 ? '' : body.slice(i, body.indexOf('$function$;', i)) }
const gate = part('entry_matrix_gate_v1')
const mc = part('aer_matrix_machine_check_v1')

test('housekeeping header, guarded bodies, post checks; nothing dropped, deleted or temporary; G3 untouched; two functions only', () => {
  expect(gate && mc).toBeTruthy()
  expect(sql).toMatch(/^-- Replaces: the dropped-row stop of security\.entry_matrix_gate_v1 \(D-R3\)$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$guard\$[\s\S]*3f71a68f69866c3f784431c970353f3a[\s\S]*bcd549d429c3f35f6f1be026245c3f57[\s\S]*end \$guard\$/)
  expect(body).toMatch(/do \$post\$[\s\S]*832496f19d3e3f8b79c82f402d4f50e7[\s\S]*aecf6de31bad400aabc01924c71a8464[\s\S]*end \$post\$/)
  expect((body.match(/CREATE OR REPLACE FUNCTION|create or replace function/g) || []).length).toBe(2)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|alter\s+table|create\s+table|cron\.schedule|platform_toolset_settings/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1/)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|https?:\/\//i)
})

test('the gate: dropped rows and missing countries are named gaps, not a stop; every other stop is unchanged', () => {
  expect(gate).toContain("v_gaps := v_gaps || format('the reader dropped %s published row(s) that no admitted row covers (%s)%s: a named gap")
  expect(gate).not.toContain("so the read is incomplete: replace it with a corrected read, or reject it")
  expect(gate).toContain("'dropped_lost', v_lost")
  expect(gate).toContain("'countries_missing', v_missing")
  expect(gate).toContain("'gaps', to_jsonb(v_gaps)")
  expect(gate).toContain("v_why := v_why || format('the read has not finished (%s)'")
  expect(gate).toContain("the read is not of the source''s current stored copy")
  expect(gate).toContain("the reader''s completeness check did not pass (%s)")
  expect(gate).toContain("rows changed since the read")
  expect(gate).toContain("qualification row(s) belong to a course not linked to a catalogue course")
  expect(gate).toContain("group(s) of waiting rows share one identity")
  expect(gate).toContain("waiting row(s) cannot be admitted as read")
})

test('the machine check records the gaps with its decision; its other rules are unchanged', () => {
  expect(mc).toContain("'gaps', coalesce(g->'gaps', '[]'::jsonb), 'dropped_lost', coalesce(g->'dropped_lost', '[]'::jsonb)")
  expect(mc).toContain("'rule', 'change_of_admitted_table'")
  expect(mc).toContain("'rule', 'gate_incomplete'")
  expect(mc).toContain("'rule', 'audit_sample'")
})

test('the rolled-back test checks A to E on waiting reads taken by query and ends by raising the pass marker', () => {
  for (const s of ['(A)', '(B)', '(C)', '(D)', '(E)']) expect(dbt).toContain(`s2230 ${s}`)
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED s2230 entry gate: A to E;")
  expect(dbt).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/)
})

test('the screens never show a bare pass when printed rows were left out (release 385 §4): the Layer 4 card and the rule checks name the gaps', () => {
  const inbox = fs.readFileSync('src/Layer4Inbox.jsx', 'utf8')
  const checks = fs.readFileSync('src/AerRuleChecks.jsx', 'utf8')
  expect(inbox).toContain(':(gate.gaps||[]).length?<div className="l4i-why" role="note" data-l4-aer-gate="complete-with-gaps"><strong>Passed, with {fmtNumber((gate.dropped_lost||[]).length)} printed row')
  expect(inbox).toContain('<ul>{gate.gaps.map((w,n)=><li key={n}>')
  expect(inbox).toContain('These are named gaps: they are recorded with the decision and stay unwritten.')
  expect(checks).toContain("state:gate?(gate.complete===true?((gate.gaps||[]).length?'gaps':'pass'):'fail'):'none'")
  expect(checks).toContain("gaps:'Passes, with named gaps'")
  expect(fs.readFileSync('src/guide/platformGuide.js', 'utf8')).toContain('the card says "Passed, with N printed rows not taken" and lists each one as a named gap')
})
