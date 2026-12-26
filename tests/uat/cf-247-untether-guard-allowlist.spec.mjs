// Guards: RULE 0 §5 and §7; UNTETHER-01 (phase 7 allow-list guard; V743-UNTETHER-PROGRAMME.md section 5 phase 7; COORD-S1 release 148 item 1).
// Every database function, edge function and scheduled job must be classed CORE, CONSUMER, ADMIN-READ or REGISTER in the generated inventory.
// Report mode until the cutover (scripts/untether/guard-mode.json): the counts are reported, never failed; in enforce mode any object outside
// the kept classes fails. The live check runs in the Untether inventory workflow on the live snapshot.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { allowlistFindings, guardMode, KEPT, GUARDED_KINDS, allowlistAgainst, literalsAgainst, baselineOnlyFalls, readBaseline, recordBaseline, MODES } from '../../scripts/untether-guards.mjs'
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
  // release 243 §4: at the cutover a new finding fails and a count may only fall (against the recorded baseline)
  else if (mode.allowlist === 'baseline') expect(allowlistAgainst(f, readBaseline()).failures).toEqual([])
  else expect(mode.allowlist).toBe('report')
})

test('the live check runs the guard on the live snapshot in the hand-started inventory workflow', () => {
  const wf = fs.readFileSync('.github/workflows/untether-inventory.yml', 'utf8')
  expect(wf).toContain('node scripts/untether-guards.mjs allowlist --snapshot "$RUNNER_TEMP/snapshot.json" --deployed "$RUNNER_TEMP/deployed.json" --named "$RUNNER_TEMP/named.txt" | tee -a "$GITHUB_STEP_SUMMARY"')
  expect(wf).not.toMatch(/^\s*(schedule|push|pull_request):/m)
})

// COORD-S1 release 243 §4 (Untether-Cutover): the guards enforce against a recorded baseline; the baseline only falls.
test('baseline mode: a new finding or a rising count fails, a fall passes, and the baseline file only falls', () => {
  expect(MODES).toEqual(['report', 'baseline', 'enforce'])
  const snap = readSnapshot('tests/fixtures/untether/snapshot.sample.json')
  const f = allowlistFindings({ snap, rules: { ...loadRules(), chains: [] } })
  expect(f.objects.length).toBeGreaterThan(1)
  // release 246 §1: each finding carries an opaque identity (here invented ids); the identities are judged beside the counts
  const lit = { total: 3, areas: { migrations: { files: [{ file: 'supabase/migrations/a.sql', total: 2, kinds: { uuid: 2 }, ids: ['a1', 'a2'] }, { file: 'supabase/migrations/b.sql', total: 1, kinds: { host: 1 }, ids: ['b1'] }] } } }
  const base = recordBaseline({ live: f, repository: allowlistFindings(), literals: lit, source: 'test' })
  expect(allowlistAgainst(f, base).failures).toEqual([])
  // a fall passes
  const fewer = { ...f, objects: f.objects.slice(1), outside: f.outside - 1, byKindClass: { ...f.byKindClass, [`${f.objects[0].kind}:${f.objects[0].cls}`]: f.byKindClass[`${f.objects[0].kind}:${f.objects[0].cls}`] - 1 } }
  expect(allowlistAgainst(fewer, base).failures).toEqual([])
  // a new object fails, named
  const more = { ...f, objects: [...f.objects, { kind: 'function', object: 'security.brand_new_v1()', cls: 'UNPLACED' }], byKindClass: { ...f.byKindClass, 'function:UNPLACED': (f.byKindClass['function:UNPLACED'] || 0) + 1 } }
  const r = allowlistAgainst(more, base)
  expect(r.failures).toContain('new: function|security.brand_new_v1()'); expect(r.rose.length).toBe(1)
  // an object moving between two classes outside the kept ones (a review moving RETIRE to UNPLACED) is not a rise
  const o0 = f.objects[0]; const other = o0.cls === 'UNPLACED' ? 'RETIRE' : 'UNPLACED'
  const moved = { ...f, objects: [{ ...o0, cls: other }, ...f.objects.slice(1)], byKindClass: { ...f.byKindClass, [`${o0.kind}:${o0.cls}`]: f.byKindClass[`${o0.kind}:${o0.cls}`] - 1, [`${o0.kind}:${other}`]: (f.byKindClass[`${o0.kind}:${other}`] || 0) + 1 } }
  expect(allowlistAgainst(moved, base).failures).toEqual([])
  // no baseline for the scope fails closed
  expect(allowlistAgainst(f, { allowlist: {} }).failures[0]).toMatch(/fail closed/)
  // literals: a rise, a new file or a new identity fails; a fall passes
  expect(literalsAgainst(lit, base).failures).toEqual([])
  expect(literalsAgainst({ areas: { migrations: { files: [{ file: 'supabase/migrations/a.sql', total: 1, kinds: { uuid: 1 }, ids: ['a1'] }] } } }, base).failures).toEqual([])
  expect(literalsAgainst({ areas: { migrations: { files: [{ file: 'supabase/migrations/a.sql', total: 3, kinds: { uuid: 3 }, ids: ['a1', 'a2'] }, { file: 'supabase/migrations/c.sql', total: 1, kinds: { host: 1 }, ids: ['c1'] }] } } }, base).failures).toEqual(['supabase/migrations/a.sql uuid: 2 -> 3', 'supabase/migrations/c.sql new finding c1', 'supabase/migrations/c.sql host: 0 -> 1'])
  // a new kind in a known file is a new finding even when the file's total does not rise
  expect(literalsAgainst({ areas: { migrations: { files: [{ file: 'supabase/migrations/a.sql', total: 2, kinds: { uuid: 1, host: 1 }, ids: ['a1', 'h1'] }] } } }, base).failures).toEqual(['supabase/migrations/a.sql new finding h1', 'supabase/migrations/a.sql host: 0 -> 1'])
  // findings without identities fail closed
  expect(literalsAgainst({ areas: { migrations: { files: [{ file: 'supabase/migrations/a.sql', total: 1, kinds: { uuid: 1 } }] } } }, base).failures[0]).toMatch(/no identities \(fail closed\)/)
  // the baseline file only falls
  const lower = recordBaseline({ live: fewer, repository: allowlistFindings(), literals: { total: 1, areas: { migrations: { files: [{ file: 'supabase/migrations/a.sql', total: 1, kinds: { uuid: 1 }, ids: ['a1'] }] } } } })
  expect(baselineOnlyFalls(base, lower)).toEqual([])
  expect(baselineOnlyFalls(lower, base).length).toBeGreaterThan(0)
  expect(baselineOnlyFalls(null, base)).toEqual([])
  // the recorded file holds names and counts only
  expect(JSON.stringify(base)).not.toMatch(/https?:\/\//)
})

test('the recorded baseline exists, is live and repository scoped, and only falls against main', () => {
  const b = readBaseline()
  expect(b.allowlist.repository.objects.length).toBe(b.allowlist.repository.outside)
  expect(b.allowlist.live?.objects.length).toBe(b.allowlist.live?.outside)
  expect(b.source).toMatch(/run \d+/)
  // release 246 §1: the literal baseline is the list of opaque finding identities beside the counts
  expect(b.literals.ids.length).toBeGreaterThan(0)
  expect(b.literals.ids.every((id) => /^[0-9a-f]{20}$/.test(id))).toBe(true)
  for (const [k, kinds] of Object.entries(b.literals.files)) { expect(k).toMatch(/^supabase\/(functions|migrations)\//); for (const n of Object.values(kinds)) expect(n).toBeGreaterThan(0) }
  // against main's baseline, when main holds one: nothing added, no count higher
  let prev = null
  try { prev = JSON.parse(execFileSync('git', ['show', 'origin/main:scripts/untether/guard-baseline.json'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] })) } catch { prev = null }
  test.info().annotations.push({ type: 'untether-baseline', description: prev ? 'compared with main' : 'main holds no baseline yet' })
  expect(baselineOnlyFalls(prev, b)).toEqual([])
})
