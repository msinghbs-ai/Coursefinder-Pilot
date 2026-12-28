// Guards: CF-247 B6 AdmitNow-Field-AcademicEntry, releases 354 §1, 356 §1 and 358 §1(a). GOLD2 and offering checks apply on replay. The rolled-back proof must distinguish identity refusal from an existing row and verify the actual receipt.
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'

// Source contracts for the s2226 rehearsal. No database or service calls.
const proof = readFileSync('supabase/tests/s2226_course_entry_clause_submit.sql', 'utf8')
  .replace(/--[^\n]*/g, '').replace(/\s+/g, ' ')

// Inspect each invocation with its own assertions. A reason in a comment, a
// different call or a list of acceptable outcomes cannot prove this refusal.
const calls = proof.split(/\bv_res\s*:=\s*security\.course_entry_clause_submit_v1\s*\(/i).slice(1)
function requiresValue(block, field, value) {
  const actual = "v_res\\s*->>\\s*'" + field + "'"
  const expected = "'" + value + "'"
  return new RegExp(actual + '\\s+is distinct from\\s*' + expected, 'i').test(block)
    || new RegExp("coalesce\\(\\s*" + actual + "\\s*,\\s*''\\s*\\)\\s*(?:<>|!=)\\s*" + expected, 'i').test(block)
}

test('a different copy with no course code must fail GOLD2 even before any live row exists', () => {
  const firstWrite = calls.findIndex(c => /'outcome'\s*(?:<>|!=|is distinct from)\s*'written'/i.test(c))
  expect(firstWrite, 'keep the successful write control').toBeGreaterThan(0)
  const refusesIdentity = c => requiresValue(c, 'outcome', 'layer4') && requiresValue(c, 'why', 'GOLD2_NOT_PROVEN_ON_COPY')
  expect(calls.slice(0, firstWrite).some(refusesIdentity), 'use a distinct address and no matching code before the write').toBe(true)
})

test('same words cannot bypass the identity and offering holds on replay', () => {
  const migration = readFileSync('supabase/migrations/20261217229300_cf247_s2226_course_entry_clause_submit.sql', 'utf8')
    .replace(/--[^\n]*/g, '').replace(/\s+/g, ' ')
  const writer = migration.split('as $function$')[1].split('end $function$')[0]
  const replay = writer.indexOf("'outcome', 'already'")
  expect(replay).toBeGreaterThan(-1)
  const checks = writer.slice(0, replay)
  for (const reason of ['GOLD2_NOT_PROVEN_ON_COPY', 'INTERNATIONAL_OFFERING_NOT_PROVEN', 'OFFERING_ONLINE_ONLY']) {
    expect(checks, reason + ' must be decided before returning already').toContain("'" + reason + "'")
  }
  expect(calls.some(c => requiresValue(c, 'outcome', 'already')), 'keep a null-safe valid replay control').toBe(true)
})

test('a missing receipt after-image or a different row fails the written case', () => {
  const receipt = calls.find(c => /from pipeline\.admin_control_events/i.test(c))
  expect(receipt).toBeDefined()
  expect(receipt).toMatch(/v_ev\s+is null/i)
  expect(receipt).toMatch(/v_ev\s*->\s*'after'\s*(?:->>\s*'id'\s*is distinct from\s*v_row\.id::text|is distinct from\s*to_jsonb\(v_row\))/i)
})
