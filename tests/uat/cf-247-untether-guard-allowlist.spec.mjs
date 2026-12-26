// Guards: RULE 0 §5 and §7; UNTETHER-01 (phase 7 allow-list guard; V743-UNTETHER-PROGRAMME.md section 5 phase 7; COORD-S1 release 148 item 1).
// Every database function, edge function and scheduled job must be classed CORE, CONSUMER, ADMIN-READ or REGISTER in the generated inventory.
// Report mode until the cutover (scripts/untether/guard-mode.json): the counts are reported, never failed; in enforce mode any object outside
// the kept classes fails. The live check runs in the Untether inventory workflow on the live snapshot.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { allowlistFindings, guardMode, KEPT, GUARDED_KINDS } from '../../scripts/untether-guards.mjs'
import { loadRules, readSnapshot } from '../../scripts/untether-inventory.mjs'

const mode = guardMode()

test('the guard judges functions, edge functions and jobs against the kept classes only', () => {
  expect(KEPT).toEqual(['CORE', 'CONSUMER', 'ADMIN-READ', 'REGISTER'])
  expect(GUARDED_KINDS).toEqual(['function', 'edge_function', 'job'])
  const snap = readSnapshot('tests/fixtures/untether/snapshot.sample.json')
  const f = allowlistFindings({ snap, rules: { ...loadRules(), chains: [] } })
  expect(f.scope).toBe('live')
  for (const o of f.objects) { expect(GUARDED_KINDS).toContain(o.kind); expect(KEPT).not.toContain(o.cls) }
  expect(f.outside).toBe(f.objects.length)
  // deterministic
  expect(allowlistFindings({ snap, rules: { ...loadRules(), chains: [] } })).toEqual(f)
})

test('this repository: edge functions outside the kept classes (report now, fail after the cutover)', () => {
  const f = allowlistFindings()
  expect(f.scope).toBe('repository')
  test.info().annotations.push({ type: 'untether-allowlist', description: `${mode.allowlist}: ${f.outside} of ${f.judged} edge functions outside the kept classes ${JSON.stringify(f.byKindClass)}` })
  console.log(`Allow-list guard (${mode.allowlist}, repository): ${f.outside} of ${f.judged} edge functions outside ${JSON.stringify(f.byKindClass)}`)
  if (mode.allowlist === 'enforce') expect(f.objects).toEqual([])
  else expect(mode.allowlist).toBe('report')
})

test('the live check runs the guard on the live snapshot in the hand-started inventory workflow', () => {
  const wf = fs.readFileSync('.github/workflows/untether-inventory.yml', 'utf8')
  expect(wf).toContain('node scripts/untether-guards.mjs allowlist --snapshot "$RUNNER_TEMP/snapshot.json" --deployed "$RUNNER_TEMP/deployed.json" --named "$RUNNER_TEMP/named.txt" | tee -a "$GITHUB_STEP_SUMMARY"')
  expect(wf).not.toMatch(/^\s*(schedule|push|pull_request):/m)
})
