// Guards: CF-247 release 269 §3, s2221. A different audience or an unknown year cannot exempt an international fee-list fill from the newest-copy check.
// Offline source contract. S1 exercises the two writer cases in a rolled-back fixture.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

function latestWriter() {
  const dir = 'supabase/migrations'
  const start = /create\s+(?:or\s+replace\s+)?function\s+public\.svc_fee_schedule_apply\s*\(/i
  for (const file of fs.readdirSync(dir).filter(x => x.endsWith('.sql') && x >= '20261217228190').sort().reverse()) {
    const src = fs.readFileSync(dir + '/' + file, 'utf8').replace(/\/\*[\s\S]*?\*\/|--[^\n]*/g, ' ')
    const at = src.search(start)
    if (at < 0) continue
    const body = src.slice(at).match(/\bas\s+(\$\w*\$)([\s\S]*?)\1\s*;/i)
    if (!body) throw new Error('Cannot read fee-list writer in ' + file)
    return body[2].replace(/\s+/g, ' ').toLowerCase()
  }
  throw new Error('No fee-list writer definition found')
}

function scope(body) {
  const current = body.match(/from catalogue\.course_fees f\s+where (.*?)\)\s+(?:as )?cur\b/)
  if (!current) throw new Error('Cannot locate the current tuition lookup')
  const check = body.indexOf('security.fee_slot_newest_held_v1(')
  const write = body.indexOf('public.svc_coursefacts_apply_record(')
  if (check < 0 || check >= write) throw new Error('Missing newest-copy check before the fee-list write')
  return { lookup: current[1], beforeCheck: body.slice(0, check) }
}

const writer = scope(latestWriter())

test('a same-year domestic fee equal to the list amount cannot stand in for international tuition', () => {
  // The international slot is empty but has newer superseded evidence for a different amount.
  expect(writer.lookup).toMatch(/\bf\.audience\s*(?:=|is not distinct from)\s*'international'/)
})

test('an active fee without a year cannot bypass the held-copy comparison', () => {
  // An object with a null fee_year makes NOT (true AND unknown) unknown.
  // Filter undated rows, compare years null-safely or always compare copies.
  const excludesUndated = /\bf\.fee_year\s+is not null\b/.test(writer.lookup)
  const nullableExemption = /if not\s*\(\s*r\.cur is not null and\s*\(r\.cur\s*->>\s*'fee_year'\)\s*::\s*(?:int|integer)\s*=\s*p_fee_year\s*\)\s*then\s*v_hold\s*:=\s*$/
  expect(excludesUndated || !nullableExemption.test(writer.beforeCheck)).toBe(true)
})
