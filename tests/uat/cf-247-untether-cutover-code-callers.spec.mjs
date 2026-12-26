// Guards: UNTETHER-01 phase 5 cutover manifest, COORD-S1 release 250 §2 (S1-Acceptance 17:35 P0): anything called from a UI root, a Worker, a workflow or another live edge function is never marked retiring unless that caller retires in the same release; the switch route refuses a manifest generated before this rule.
// Fixtures on the sample snapshot and invented code files only (no database, no live call). Each case has its control.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { buildInventory, loadRules, readSnapshot, toCsvRows, readRepo } from '../../scripts/untether-inventory.mjs'
import { buildManifest, sqlTest, CODE_CALLER_RULE } from '../../scripts/untether/cutover-manifest.mjs'

const EMPTY_REPO = { edges: [], edgeText: {}, srcFiles: [], specFiles: [], guideFiles: [], workerFiles: [], workflowFiles: [], sharedText: '' }
function retiring(repoExtra = {}, snapEdit = () => {}) {
  const snap = readSnapshot('tests/fixtures/untether/snapshot.sample.json')
  snapEdit(snap)
  const rows = buildInventory(snap, { ...EMPTY_REPO, ...repoExtra }, { ...loadRules(), chains: [] }, { screens: [], namedDocs: [] })
  const csv = toCsvRows(rows)
  return { names: buildManifest(csv, 'fixture').retiring.map((x) => `${x.kind}|${x.name}`), csv }
}
const FN = 'function|security.nobody_calls_me_v1'

test('control: an object nobody calls is on the retirement list', () => {
  expect(retiring().names).toContain(FN)
})

for (const [where, extra] of [
  ['a screen (UI root)', { srcFiles: [{ file: 'src/Invented.jsx', text: "supabase.rpc('nobody_calls_me_v1')" }] }],
  ['a Worker', { workerFiles: [{ file: 'cloudflare/invented/src/index.ts', text: "const u = '/rest/v1/rpc/nobody_calls_me_v1'" }] }],
  ['a workflow', { workflowFiles: [{ file: '.github/workflows/invented.yml', text: 'run: psql -c "select security.nobody_calls_me_v1()"' }] }],
]) {
  test(`an object called from ${where} is held code-caller and never retiring`, () => {
    const r = retiring(extra)
    expect(r.names).not.toContain(FN)
    expect(r.csv.find((x) => x.object.startsWith('security.nobody_calls_me_v1('))?.holds).toContain('code-caller')
    expect(Number(r.csv.find((x) => x.object.startsWith('security.nobody_calls_me_v1('))?.code_callers)).toBe(1)
  })
}

test('a CONFIG-SOURCE edge function the app calls stays off the list (the admin-user-management case)', () => {
  const edge = { edges: ['invented-user-admin'], edgeText: { 'invented-user-admin': 'fetch("https://invented.example.edu.au/x")' } }
  const control = retiring(edge)
  expect(control.csv.find((x) => x.object === 'invented-user-admin')?.class).toBe('CONFIG-SOURCE')
  expect(control.names).toContain('edge_function|invented-user-admin')
  const called = retiring({ ...edge, srcFiles: [{ file: 'src/invented-api.js', text: "supabase.functions.invoke('invented-user-admin', { body })" }] })
  expect(called.names).not.toContain('edge_function|invented-user-admin')
})

test('an object called only by an edge function that retires in the same release may retire; one called by a kept edge may not', () => {
  const retiringEdge = { edges: ['invented-old-loader'], edgeText: { 'invented-old-loader': "svc.rpc('nobody_calls_me_v1')" } }
  expect(retiring(retiringEdge).names).toEqual(expect.arrayContaining(['edge_function|invented-old-loader', FN]))
  // the same edge, now called by a screen: it stays, and so does what it calls
  const kept = retiring({ ...retiringEdge, srcFiles: [{ file: 'src/Invented.jsx', text: "supabase.functions.invoke('invented-old-loader')" }] })
  expect(kept.names).not.toContain('edge_function|invented-old-loader')
  expect(kept.names).not.toContain(FN)
})

test('fail closed: an inventory without code_callers is refused, an empty code read stops the run, and the manifest names the rule', () => {
  const { csv } = retiring()
  expect(() => buildManifest(csv.map(({ code_callers, ...r }) => r), 'old')).toThrow(/not generated with the code-caller rule/)
  const m = buildManifest(csv, 'fixture')
  expect(m.code_caller_rule).toBe(CODE_CALLER_RULE)
  expect(sqlTest(m)).toContain(`"code_caller_rule":"${CODE_CALLER_RULE}"`)
  // the real read of this head finds every kind of code caller
  const repo = readRepo({ rules: loadRules() })
  for (const k of ['srcFiles', 'workerFiles', 'workflowFiles']) expect(repo[k].length).toBeGreaterThan(0)
})

test('the switch route refuses a manifest generated before the rule', () => {
  const mig = fs.readFileSync('supabase/migrations/20261217229000_cf247_s2197_untether_cutover.sql', 'utf8')
  expect(mig).toContain(`if p_manifest ->> 'code_caller_rule' is distinct from '${CODE_CALLER_RULE}' then`)
  expect(mig).toContain('INVALID_INPUT: the manifest was not generated with the code-caller rule')
})
