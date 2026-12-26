// Guards: UNTETHER-01 phase 7 literal guard in baseline mode compares finding identities, not counts (COORD-S1 release 246 §1; release 244 §2 (i); SS-Programme-Control P0 HOLD 26 Dec 2026 16:16).
// Fixtures on invented files only (no repository read, no database, no live call). Each literal finding has an opaque identity, a digest of
// file, kind and normalised literal; the runtime guard (literalsAgainst) and baseline-check (baselineOnlyFalls) both fail on any identity
// the baseline does not hold, whatever the counts do, and a kind's count may still only fall. Three negative fixtures and one control.
import { test, expect } from '@playwright/test'
import { literalFindingsFromTexts, literalsAgainst, baselineOnlyFalls, recordBaseline, literalIdentity } from '../../scripts/untether-guards.mjs'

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
