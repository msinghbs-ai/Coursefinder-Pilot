// Guards: UNTETHER-01 phase 1, Untether-Inventory (Platform Admin approval 19 Dec 2026 20:15 AEDT; V743-UNTETHER-PROGRAMME.md sections 4 to 6): the
// generator gives every object exactly one class from the reviewed rules (G3 first, register status, decided conversions, literal kinds, use),
// carries the gate A lists, never writes a literal value, is deterministic, and its live check fails on any class change; its workflow is
// hand-started, read-only and has no schedule.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { buildInventory, loadRules, readSnapshot, csvText, compareCsv, markdown, CLASSES } from '../../scripts/untether-inventory.mjs'

const snap = readSnapshot('tests/fixtures/untether/snapshot.sample.json')
const rules = loadRules()
const repo = {
  edges: ['website-api-v2', 'layer1-ca-example-programs', 'layer1-cricos', 'coverage-sweep', 'dead-probe'],
  srcFiles: [{ file: 'src/A.jsx', text: 'svc.rpc("admin_reader_read")' }], guideFiles: [{ file: 'src/guide/g.js', text: 'layer3_validate_v1' }],
  specFiles: [{ file: 'tests/uat/x.spec.mjs', text: '// Guards: x\nnobody_calls_me_v1' }],
  edgeText: { 'website-api-v2': 'api.courses_list', 'layer1-ca-example-programs': '', 'layer1-cricos': 'layer1_register_load_v1', 'coverage-sweep': '', 'dead-probe': '' }, sharedText: '' }
const screens = [{ key: 'layer2', page: 'layer2', label: 'Layer 2/3' }, { key: 'courses', page: 'courses', label: 'Courses' }]
const build = () => buildInventory(snap, repo, rules, { screens })
const cls = (rows, sig) => rows.find((r) => r.sig === sig)?.cls

test('every object gets exactly one known class', () => {
  const rows = build()
  expect(new Set(rows.map((r) => r.key)).size).toBe(rows.length)
  for (const r of rows) expect(CLASSES, r.key).toContain(r.cls)
})

test('the class order: G3 first, register status, decided conversions, literals, use, admin, module', () => {
  const rows = build()
  expect(cls(rows, 'public.website_v2_course(text)')).toBe('CONSUMER')
  expect(cls(rows, 'api.courses_list(uuid,text)')).toBe('CONSUMER')
  expect(cls(rows, 'catalogue.campuses')).toBe('CONSUMER')
  expect(cls(rows, 'website-api-v2')).toBe('CONSUMER')
  expect(cls(rows, 'security.old_retiring_v1()')).toBe('RETIRE')
  expect(cls(rows, 'security.layer3_validate_v1()')).toBe('RETIRE')
  expect(cls(rows, 'layer1-ca-example-programs')).toBe('CONFIG-SOURCE')
  expect(cls(rows, 'layer1-cricos')).toBe('REGISTER')
  expect(cls(rows, 'security.layer1_register_load_v1(text)')).toBe('REGISTER')
  expect(cls(rows, 'security.fee_reader_one_uni_v1()')).toBe('CONFIG-SOURCE')
  expect(cls(rows, 'security.reader_rule_set_v1(uuid,text,jsonb)')).toBe('CORE')
  expect(cls(rows, 'security.d74_check_v1()')).toBe('CORE')
  expect(cls(rows, 'public.admin_reader_read()')).toBe('ADMIN-READ')
  expect(cls(rows, 'coverage-sweep')).toBe('CORE')
  // edge function sources are scanned for the same literal kinds (counts only)
  const r2 = buildInventory(snap, { ...repo, edgeText: { ...repo.edgeText, 'coverage-sweep': "if (row.iso_alpha2 === 'XX') host = 'https://example.invalid'" } }, rules, { screens })
  expect(cls(r2, 'coverage-sweep')).toBe('CONFIG-SOURCE')
  expect(r2.find((r) => r.sig === 'coverage-sweep').lit).toEqual(['host', 'country_branch'])
  expect(cls(rows, 'dead-probe')).toBe('RETIRE')
  expect(cls(rows, 'pipeline.orphan_table')).toBe('RETIRE')
  // a function called only by an unused function is unused too (fixed point); tests alone do not keep anything
  expect(cls(rows, 'security.only_called_by_unused_v1()')).toBe('RETIRE')
  expect(rows.find((r) => r.sig === 'security.nobody_calls_me_v1()').why).toMatch(/named only by tests/)
  expect(rows.filter((r) => r.kind === 'core_gap').map((r) => r.sig)).toEqual(['C1', 'C2', 'C3', 'C4', 'C5', 'C6'])
})

test('jobs, settings, screens, specs and guides follow what they name; paused jobs go to the gate A list', () => {
  const rows = build()
  expect(cls(rows, 'd74-runner')).toBe('CORE')
  expect(cls(rows, 'uni-fee-reader')).toBe('CONFIG-SOURCE')
  expect(cls(rows, 'register-loader')).toBe('REGISTER')
  const paused = rows.filter((r) => r.decision === 'gate A: paused-job list').map((r) => r.name).sort()
  expect(paused).toEqual(['legacy-layer3', 'paused-worker'])
  expect(cls(rows, 'legacy-layer3')).toBe('RETIRE')
  // a paused job keeps what it calls alive until the Platform Admin decides the list
  expect(cls(rows, 'security.paused_worker_v1()')).not.toBe('RETIRE')
  expect(cls(rows, 'pipeline.batch.d74')).toBe('CORE')
  expect(cls(rows, 'pipeline.batch.l3')).toBe('RETIRE')
  expect(cls(rows, 'layer2')).toBe('RETIRE')
  expect(cls(rows, 'courses')).toBe('ADMIN-READ')
  expect(cls(rows, 'tests/uat/x.spec.mjs')).toBe('RETIRE')
  expect(cls(rows, 'src/guide/g.js')).toBe('RETIRE')
})

test('output carries literal kinds and counts only, gate A sections, and is deterministic', () => {
  const rows = build()
  const csv = csvText(rows)
  expect(csvText(build())).toBe(csv)
  expect(csv).toMatch(/security\.fee_reader_one_uni_v1\(\),CONFIG-SOURCE,.*uuid:3 host:1/)
  expect(csv).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(csv).not.toMatch(/https?:\/\//)
  const md = markdown(rows, snap, rules, { commit: 'c', rulesMd5: 'r', genMd5: 'g' })
  for (const h of ['## 1. Counts by kind and class', '### 2.1 Paused jobs (2;', '### 2.2 F7, the alert outbox', '### 2.3 Reader container redeploy', '## 3. CORE-GAP', '## 7. UNPLACED']) expect(md).toContain(h)
  expect(md).toContain('Never edit by hand')
})

test('the live check passes on the same classes and fails on any class change', () => {
  const rows = build()
  const csv = csvText(rows)
  expect(compareCsv(csv, rows)).toEqual([])
  const changed = csv.replace('security.d74_check_v1(),CORE', 'security.d74_check_v1(),RETIRE')
  expect(compareCsv(changed, rows)).toEqual(['changed: function|security.d74_check_v1()'])
  const missing = csv.split('\n').filter((l) => !l.includes('pipeline.orphan_table')).join('\n')
  expect(compareCsv(missing, rows)).toEqual(['new: table|pipeline.orphan_table'])
})

test('the snapshot is read-only and the workflow is hand-started with no schedule', () => {
  const sql = fs.readFileSync('scripts/untether/snapshot.sql', 'utf8').replace(/--[^\n]*/g, '')
  expect(sql).not.toMatch(/\b(insert|update|delete|create|alter|drop|truncate|grant|call|perform)\b/i)
  expect(sql).not.toMatch(/'src',\s*f\.src|prosrc'/)
  const wf = fs.readFileSync('.github/workflows/untether-inventory.yml', 'utf8')
  expect(wf).toMatch(/on:\n  workflow_dispatch:/)
  expect(wf).not.toMatch(/^\s*(schedule|push|pull_request):/m)
  expect(wf).toContain('scripts/ci/load-gate.sh job')
  // it writes only to its own never-merged snapshot branch (as the component register does), and only on a generating run
  expect(wf).toMatch(/contents: write/)
  const pushes = [...wf.matchAll(/git push[^\n]*/g)].map((m) => m[0])
  expect(pushes).toEqual(['git push -f origin untether-inventory-snapshot'])
  expect(wf).toMatch(/if: \$\{\{ inputs\.check != 'true' \}\}\n\s+run: \|\n\s+git config/)
})
