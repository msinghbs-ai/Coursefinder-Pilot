// Guards: CF-247 s2053 and s2057 UI-ReaderGateMaintenance MAINT-08 filtered review (Platform Admin approval admin #3498; PC-V743-ACCEPT-0023, -0024 and -0025 counterexamples): a field-filtered view cannot prove the all-fields review complete (an empty, incomplete or own-row-only response), so no row is selectable there; it stays for inspection (shared, conflicting and filtered reasons shown); selection is made only in the unfiltered all-fields review, where a shared draft stays unselectable and a singleton is selectable; the loader accepts an all-fields response only with a blank field scope
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { reviewSelection } from '../../src/lib/review-selection.js'

const P1 = '11111111-1111-1111-1111-111111111111', P2 = '22222222-2222-2222-2222-222222222222'
const members = [{ code: 'AAA111A', provider_id: P1, match_state: 'matched' }, { code: 'BBB222B', provider_id: P2, match_state: 'matched' }]
const FUTURE = Date.now() + 86_400_000
const prow = (pid, code, field, module, id, digest = 'd8') => ({ id, provider_id: pid, field, code, year: 2027, cohort: 'AU53', module,
  active: { version: 7, digest: 'a7' }, draft: { version: 8, state: 'qualified', parent: 'a7', digest, author: 'cron', reason: 'x', diff: [{ path: 'p', before: 1, after: 2 }] },
  qualification: { state: 'passed', id: '9', reviewer: 'r@x', digest, image: 'img', gate: 'g', dependencies: 'dep', review_id: id, expires_ms: FUTURE },
  image: 'img', gate: 'g', dependencies: 'dep', guard: 'clear', descendants: 'clear', blocked: false, locked: false, paused: false, reviewable: true })
const row = (pid, code, field) => ({ code, provider_id: pid, field, year: 2027, module_active_version: 7 })
const SHARED = `${P1}:intakes:8`, SINGLE = `${P2}:intakes:8`
const ALL = [prow(P1, 'AAA111A', 'intakes', 'intakes', SHARED), prow(P1, 'AAA111A', 'deadline', 'intakes', SHARED), prow(P2, 'BBB222B', 'intakes', 'intakes', SINGLE)]
const fscope = { cohort: 'AU53', provider: '', field: 'intakes', year: 2027, seq: 1 }
const fpanel = { scope: fscope, snapshot: 's', image: 'img', rows: ALL.filter(r => r.field === 'intakes') }
const fd = { year: 2027, rows: [row(P1, 'AAA111A', 'intakes'), row(P2, 'BBB222B', 'intakes')] }
const run = (sharedFields) => Object.fromEntries(reviewSelection({ d: fd, members, scope: fscope, panel: fpanel, now: Date.now(), sharedFields }).rows.map(x => [x.row.code, x]))
const byId = rows => { const m = new Map(); for (const x of rows) { if (!m.has(x.id)) m.set(x.id, []); m.get(x.id).push(x) } return m }

test('s2057: a filtered view selects nothing, whatever the all-fields response (the PC counterexamples included)', () => {
  // ACCEPT-0023 (empty), ACCEPT-0024 (each draft's own row only, no siblings), none, and complete
  for (const m of [null, new Map(), byId([ALL[0], ALL[2]]), byId(ALL)]) {
    const r = run(m)
    expect(r.AAA111A.token).toBeNull()
    expect(r.BBB222B).toMatchObject({ reason: 'filtered_view', token: null })
  }
  // a complete response still names the shared draft and conflicts for inspection
  expect(run(byId(ALL)).AAA111A).toMatchObject({ reason: 'shared_draft', fieldsOfDraft: ['deadline', 'intakes'] })
  expect(run(byId([{ ...ALL[0], draft: { ...ALL[0].draft, digest: 'other' } }, ALL[1], ALL[2]])).AAA111A).toMatchObject({ reason: 'conflicting_review', token: null })
  expect(reviewSelection({ d: fd, members, scope: fscope, panel: fpanel, now: Date.now(), selected: ['x'], sharedFields: byId(ALL) }).reviewIds).toEqual([])
})

test('s2057: the unfiltered all-fields review selects the singleton and never the shared draft', () => {
  const scope = { ...fscope, field: '' }, panel = { scope, snapshot: 's', image: 'img', rows: ALL }
  const d = { year: 2027, rows: [row(P1, 'AAA111A', 'intakes'), row(P1, 'AAA111A', 'deadline'), row(P2, 'BBB222B', 'intakes')] }
  const rows = reviewSelection({ d, members, scope, panel, now: Date.now() }).rows
  expect(rows.filter(x => x.row.code === 'AAA111A').every(x => x.token === null && x.reason === 'shared_draft')).toBe(true)
  expect(rows.find(x => x.row.code === 'BBB222B').token).toBeTruthy()
})

test('s2057: the loader keeps an all-fields response only with a blank field scope; the screen names the reason', () => {
  const ui = fs.readFileSync('src/ReaderGateMaintenance.jsx', 'utf8'), lib = fs.readFileSync('src/lib/review-selection.js', 'utf8')
  expect(ui).toContain('if(!a?.scope?.field&&a?.scope?.cohort===r?.scope?.cohort&&')
  expect(ui).toContain("filtered_view:'Select from the all-fields review'")
  expect(lib).toContain("if (scope.field) return exclude('filtered_view')")
})
