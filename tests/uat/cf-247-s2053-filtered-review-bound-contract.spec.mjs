// Guards: CF-247 s2053 UI-ReaderGateMaintenance MAINT-08 filtered review bound to the all-fields review (Platform Admin approval admin #3498; PC-V743-ACCEPT-0023 counterexample): in a field-filtered view a draft is selectable only when the all-fields review (same scope) lists that exact draft (university, module, active and draft versions and digests) with the row's own field; a successful but empty, incomplete or mismatched all-fields response selects nothing; singletons, held rows and the server's refusals are unchanged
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
const scope = { cohort: 'AU53', provider: '', field: 'intakes', year: 2027, seq: 1 }
const panel = { scope, snapshot: 's', image: 'img', rows: ALL.filter(r => r.field === 'intakes') }
const d = { year: 2027, rows: [row(P1, 'AAA111A', 'intakes'), row(P2, 'BBB222B', 'intakes')] }
const run = (sharedFields) => Object.fromEntries(reviewSelection({ d, members, scope, panel, now: Date.now(), sharedFields }).rows.map(x => [x.row.code, x]))
const byId = rows => { const m = new Map(); for (const x of rows) { if (!m.has(x.id)) m.set(x.id, []); m.get(x.id).push(x) } return m }

test('s2053: the PC counterexample (empty all-fields map) selects nothing; complete and exact selects only the singleton', () => {
  // PC-V743-ACCEPT-0023: a successful but empty response
  for (const m of [new Map(), byId([]), byId([ALL[2]])]) {
    const r = run(m)
    expect(r.AAA111A).toMatchObject({ reason: 'shared_unknown', token: null })
  }
  // incomplete: only the deadline row of the shared draft (no intakes row), and a mismatched digest
  expect(run(byId([ALL[1], ALL[2]])).AAA111A.token).toBeNull()
  expect(run(byId([{ ...ALL[0], draft: { ...ALL[0].draft, digest: 'other' } }, ALL[1], ALL[2]])).AAA111A).toMatchObject({ reason: 'conflicting_review', token: null })
  // complete and exact: the shared draft stays unselectable as shared; the singleton is selectable
  const ok = run(byId(ALL))
  expect(ok.AAA111A).toMatchObject({ reason: 'shared_draft', token: null, fieldsOfDraft: ['deadline', 'intakes'] })
  expect(ok.BBB222B.token).toBeTruthy()
  // the singleton is not selectable from an all-fields response that does not list it
  expect(run(byId(ALL.slice(0, 2))).BBB222B).toMatchObject({ reason: 'shared_unknown', token: null })
})
