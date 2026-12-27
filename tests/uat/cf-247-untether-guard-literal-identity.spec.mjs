// Guards: UNTETHER-01 phase 7 literal guard in baseline mode compares finding identities, not counts (COORD-S1 release 246 §1; release 244 §2 (i); SS-Programme-Control P0 HOLD 26 Dec 2026 16:16). Whole word list and whole new RegExp( argument; seven-digit CRICOS codes (COORD-S1 release 250 §1 (a) and (b)). A finding joins the baseline only as a complete reviewed entry (COORD-S1 releases 329 §1 and 330 §1 (i)); the repository baseline's reviewed list is exactly one entry (release 332 §3).
// Fixtures on invented files only (no database, no live call); the one repository read is the baseline's reviewed list (release 332 §3). Each literal finding has an opaque identity, a digest of
// file, kind and normalised literal; the runtime guard (literalsAgainst) and baseline-check (baselineOnlyFalls) both fail on any identity
// the baseline does not hold, whatever the counts do, and a kind's count may still only fall. Three negative fixtures and one control.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { literalFindingsFromTexts, literalsAgainst, baselineOnlyFalls, recordBaseline, literalIdentity, reviewedAdditions } from '../../scripts/untether-guards.mjs'

const FILE = 'supabase/functions/invented-fixture/index.ts'
const EMPTY_SCOPE = { scope: 'repository', judged: 0, outside: 0, byKindClass: {}, objects: [] }
const findings = (text) => literalFindingsFromTexts({ edge_functions: { [FILE]: text } })
const baselineOf = (text) => recordBaseline({ repository: EMPTY_SCOPE, literals: findings(text) })
// both halves of the guard: the run-time check of the tree against the baseline, and baseline-check of a re-recorded baseline against it
const judge = (beforeText, afterText) => {
  const base = baselineOf(beforeText)
  return { runtime: literalsAgainst(findings(afterText), base).failures, baselineCheck: baselineOnlyFalls(base, baselineOf(afterText)) }
}

const BEFORE = [
  `const a = "111111A"`,
  `const h1 = "https://alpha.edu.au/x"`,
  `const h2 = "https://beta.edu.au/y"`,
  `const u = '00000000-0000-0000-0000-000000000001'`,
].join('\n')

test('control: an unchanged file passes both checks', () => {
  const r = judge(BEFORE, BEFORE)
  expect(r.runtime).toEqual([])
  expect(r.baselineCheck).toEqual([])
})

test('same kind, same file substitution fails although the count is unchanged', () => {
  const after = BEFORE.replace('111111A', '222222B')
  expect(findings(after).areas.edge_functions.files[0].kinds.course_code).toBe(1)
  const r = judge(BEFORE, after)
  expect(r.runtime.some((x) => / new finding [0-9a-f]{20}$/.test(x))).toBe(true)
  expect(r.runtime.some((x) => /: \d+ -> \d+$/.test(x))).toBe(false)
  expect(r.baselineCheck.some((x) => /^literals: added finding [0-9a-f]{20}$/.test(x))).toBe(true)
})

test('removing two findings and adding one new one fails although the count falls', () => {
  const after = BEFORE.replace(`const h1 = "https://alpha.edu.au/x"\n`, '').replace('https://beta.edu.au/y', 'https://gamma.edu.au/z')
  expect(findings(after).areas.edge_functions.files[0].kinds.host).toBe(1)
  const r = judge(BEFORE, after)
  expect(r.runtime.filter((x) => / new finding /.test(x))).toHaveLength(1)
  expect(r.baselineCheck.filter((x) => /added finding/.test(x))).toHaveLength(1)
})

test('a count increase of a known finding fails', () => {
  const after = `${BEFORE}\nconst again = '00000000-0000-0000-0000-000000000001'`
  const r = judge(BEFORE, after)
  expect(r.runtime).toEqual([`${FILE} uuid: 1 -> 2`])
  expect(r.baselineCheck).toEqual([`literals: ${FILE} uuid rose 1 -> 2`])
})

test('identities are opaque digests and no literal value reaches the baseline', () => {
  const base = baselineOf(BEFORE)
  expect(base.literals.ids).toHaveLength(4)
  for (const id of base.literals.ids) expect(id).toMatch(/^[0-9a-f]{20}$/)
  const text = JSON.stringify(base)
  for (const v of ['111111A', 'alpha', 'beta', '00000000-0000']) expect(text).not.toContain(v)
  // the identity depends on file, kind and literal
  expect(literalIdentity(FILE, 'course_code', '111111A')).not.toBe(literalIdentity('other.ts', 'course_code', '111111A'))
  expect(literalIdentity(FILE, 'course_code', '111111A')).not.toBe(literalIdentity(FILE, 'host', '111111A'))
  // a baseline without identities fails closed
  const { ids, ...noIds } = base.literals
  expect(literalsAgainst(findings(BEFORE), { ...base, literals: noIds }).failures[0]).toMatch(/no finding identities/)
})

// COORD-S1 release 250 §1 (a) and (b), S1-Acceptance 17:35: the identity covers the whole word list and the whole `new RegExp(` argument,
// and a seven-digit CRICOS code is a course code. Invented values only.
const LISTS = [
  `const words = ['alpha', 'beta', 'gamma', 'delta']`,
  `const rx = new RegExp('^first[a-z]+$', 'i')`,
].join('\n')

test('control: an unchanged list and pattern pass both checks', () => {
  const r = judge(LISTS, LISTS)
  expect(r.runtime).toEqual([])
  expect(r.baselineCheck).toEqual([])
})

for (const [what, after] of [
  ['changing the third entry of a word list', LISTS.replace("'gamma'", "'omega'")],
  ['adding a fifth entry to a word list', LISTS.replace("'delta']", "'delta', 'epsilon']")],
  ['changing the pattern inside new RegExp(', LISTS.replace("'^first[a-z]+$'", "'^second[a-z]+$'")],
  ['changing the flags argument of new RegExp(', LISTS.replace(", 'i')", ", 'g')")],
]) {
  test(`${what} is a new finding although the count is unchanged`, () => {
    expect(findings(after).areas.edge_functions.files[0].kinds).toEqual(findings(LISTS).areas.edge_functions.files[0].kinds)
    const r = judge(LISTS, after)
    expect(r.runtime.filter((x) => / new finding [0-9a-f]{20}$/.test(x))).toHaveLength(1)
    expect(r.baselineCheck.filter((x) => /^literals: added finding [0-9a-f]{20}$/.test(x))).toHaveLength(1)
  })
}

test('a seven-digit CRICOS code is a course code, and a new one is a new finding', () => {
  const before = `const code = "0000001"`
  expect(findings(before).areas.edge_functions.files[0].kinds.course_code).toBe(1)
  const r = judge(before, before.replace('0000001', '0000002'))
  expect(r.runtime.some((x) => / new finding [0-9a-f]{20}$/.test(x))).toBe(true)
  // six digits alone, or eight, are not a course code
  expect(findings(`const a = "000001"; const b = "00000001"`)).toEqual(expect.objectContaining({ total: 0 }))
})

// COORD-S1 releases 329 §1 and 330 §1 (i): a finding joins the baseline only as a reviewed entry that names its file, kind, identity, reason
// and approval. Invented values only.
const reviewedBaseline = (base, afterText, entries) => {
  const next = baselineOf(afterText)
  return { ...next, literals: { ...next.literals, reviewed: entries } }
}
const ADDED = `${LISTS}\nconst extra = ['one', 'two', 'three']`
const addedId = () => findings(ADDED).areas.edge_functions.files[0].ids.find((id) => !findings(LISTS).areas.edge_functions.files[0].ids.includes(id))
const entry = (over = {}) => ({ file: FILE, kind: 'word_list', id: addedId(), reason: 'invented reason', approved: 'invented approval', ...over })

test('a complete reviewed entry lets exactly that one finding join the baseline', () => {
  const base = baselineOf(LISTS)
  const next = reviewedBaseline(base, ADDED, [entry()])
  expect(baselineOnlyFalls(base, next)).toEqual([])
  expect(literalsAgainst(findings(ADDED), next).failures).toEqual([])
  // without the entry the same baseline is a rise
  const { reviewed, ...plain } = next.literals
  expect(baselineOnlyFalls(base, { ...next, literals: plain }).some((x) => /added finding/.test(x))).toBe(true)
})

for (const k of ['file', 'kind', 'id', 'reason', 'approved']) {
  test(`a reviewed entry without ${k} fails baseline-check`, () => {
    const base = baselineOf(LISTS)
    const r = baselineOnlyFalls(base, reviewedBaseline(base, ADDED, [entry({ [k]: '' })]))
    expect(r.length).toBeGreaterThan(0)
  })
}

test('one reviewed entry does not admit a second new finding in the same file and kind', () => {
  const base = baselineOf(LISTS)
  const two = `${ADDED}\nconst more = ['four', 'five', 'six']`
  const r = baselineOnlyFalls(base, reviewedBaseline(base, two, [entry()]))
  expect(r.filter((x) => /^literals: added finding [0-9a-f]{20}$/.test(x))).toHaveLength(1)
  expect(r.some((x) => /word_list rose 1 -> 3$/.test(x))).toBe(true)
})

test('a reviewed entry must name a finding the baseline holds for that file and kind', () => {
  const base = baselineOf(LISTS)
  const next = reviewedBaseline(base, ADDED, [entry()])
  expect(reviewedAdditions(base, { ...next, literals: { ...next.literals, reviewed: [entry({ id: '0'.repeat(20) })] } }).invalid).toHaveLength(1)
  expect(reviewedAdditions(base, { ...next, literals: { ...next.literals, reviewed: [entry({ kind: 'host' })] } }).invalid).toHaveLength(1)
  // an entry the base already holds adds nothing new
  expect(reviewedAdditions(next, next).added).toEqual([])
})

test('a re-recorded baseline keeps a reviewed entry while its finding is there, and drops it when the finding is gone', () => {
  const kept = recordBaseline({ repository: EMPTY_SCOPE, literals: findings(ADDED), reviewed: [entry()] })
  expect(kept.literals.reviewed).toEqual([entry()])
  const gone = recordBaseline({ repository: EMPTY_SCOPE, literals: findings(LISTS), reviewed: [entry()] })
  expect(gone.literals.reviewed).toBeUndefined()
})

// COORD-S1 release 332 §3: the reviewed list is held to exactly the one entry S1-Acceptance reviews on #2579, so a second entry needs a
// visible change to this spec, never only approval text written into the baseline by the same pull request.
const REVIEWED_EXACT = [{ file: 'supabase/functions/fee-schedule-etl/ops-dispatch.ts', kind: 'word_list', id: '7c59198d7da994b09535' }]
test('the repository baseline holds exactly the one reviewed entry this spec names', () => {
  const b = JSON.parse(fs.readFileSync(new URL('../../scripts/untether/guard-baseline.json', import.meta.url), 'utf8'))
  const got = (b.literals?.reviewed || []).map(({ file, kind, id }) => ({ file, kind, id }))
  expect(got).toEqual(REVIEWED_EXACT)
  for (const r of b.literals.reviewed) for (const k of ['reason', 'approved']) expect(typeof r[k] === 'string' && r[k].trim().length > 0).toBe(true)
})
