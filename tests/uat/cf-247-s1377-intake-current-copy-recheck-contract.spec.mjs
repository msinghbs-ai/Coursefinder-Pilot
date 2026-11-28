// Guards: CF-247 s1377, PC-20261129-0557-DELIVERY (Chisholm 118366A b863ea77 and 108814J 10163b10 rejected 'quote not on stored copy' against copies of 1 Oct and 18-19 Nov; reconcile through the existing no-paid refresh, no replay) and SS-Programme-Control 27 Nov 2026 21:08 AEDT approved scoped exception 1 (structured intake proves quotes on the platform's own copies): a quote not printed on an older stored copy is checked once on the current page, read directly ($0, robots respected, once per address), before it is rejected
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { foldText, quoteOnPage } from '../../supabase/functions/coverage-sweep/intake.ts'

const ix = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
const m = ix.slice(ix.indexOf('if (mode === "intake_verify") {'), ix.indexOf('if (mode === "burst_read") {'))

test('s1377: the re-check runs only for a quote not found on a leased stored copy, with direct reads switched on, through the same once-per-address read', () => {
  expect(m).toContain('if (!q.found && leasedCopy && fetchOn && /^https:\\/\\//.test(String(p.url || ""))) {')
  expect(m).toContain('const leasedCopy = !!p.storage_path;')
  expect(m).toContain('const fetchOn = Number(lease?.fetch_on) >= 1;')
  // one helper for both reads: the first read of a page with no stored copy and the re-check share fetched (once per address in a call)
  expect(m.match(/await readOnce\(it, p\)/g)).toHaveLength(2)
  expect(m.match(/await readDirect\(p\.url\)/g)).toHaveLength(1)
  expect(m).toContain('fetched.set(p.url, f)')
  // the proof moves to the current copy only when the quote is found there; otherwise the original result (not found) stands
  expect(m).toContain('if (q2.found) { p.storage_path = f.storage_path; p.evidence_id = f.evidence_id; p.mime = "text/html"; q = { found: true, reason: "on_current_copy" } }')
  expect(m).toContain('if (f?.evidence_id && f.storage_path !== p.storage_path) {')
})

test('s1377: nothing else changes in the intake: no model, no Firecrawl, no direct write; the database still decides through record', () => {
  expect(m).toContain('p_action: "record"')
  expect(m).toContain('p_action: "store"')
  expect(m).not.toMatch(/cascadeFetch|fcx\.|useFc|openrouter|insert|\.from\("[a-z_]+"\)\.(insert|update|upsert)/)
})

test('s1377: the proof check itself is unchanged: an exact folded quote passes on the current page and still fails when the page does not print it', () => {
  const older = foldText('Entry requirements: Completion of Australian Year 12. Must be at least 17 years of age.')
  const current = foldText('Entry requirements: Completion of Australian Year 12 or equivalent. Must be at least 18 years of age at enrolment.')
  const quote = 'Must be at least 18 years of age at enrolment.'
  expect(quoteOnPage(older, quote).found).toBe(false)
  expect(quoteOnPage(current, quote).found).toBe(true)
  expect(quoteOnPage(current, 'Must be at least 21 years of age at enrolment.').found).toBe(false)
})
