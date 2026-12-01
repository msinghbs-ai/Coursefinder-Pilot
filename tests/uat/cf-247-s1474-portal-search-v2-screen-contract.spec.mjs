// Guards: CF-247 s1474 (PC-20261130-WEEKEND-24X7-DELIVERY; S1-Portal-UX-Search design §4.5 and §18.3, decisions D-PUX-5 and D-PUX-6; S1-Portal-Admin-Config §24.7 S6c screen part, fixture unit U-S6C-NOTICE): the Courses screen calls the search the Portal setting search_function_version chooses (v1 when absent or unknown, so v1 stays the rollback without a deploy); a v1 or v2 reply is shown one way: exact matches first, then "Not exact matches" kept apart, labelled, collapsed by default, each naming the filters it misses; a v2 statement, sort choice, unresolved words and the "We left out something that looked like personal details." line are shown as the database sends them and never echo what was removed. Synthetic data only.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const S = () => import('../../portal/src/lib/search.js')
const courses = fs.readFileSync('portal/src/screens/Courses.jsx', 'utf8')
const card = (id, title) => ({ course_id: id, title, provider_name: 'Example Institute (synthetic)', level: 'Bachelor', fee: null })

test('D-PUX-5: v1 unless the Portal setting says v2', async () => {
  const { searchFunction, SEARCH_V1, SEARCH_V2 } = await S()
  expect(searchFunction({})).toBe(SEARCH_V1)
  expect(searchFunction(null)).toBe(SEARCH_V1)
  expect(searchFunction({ search_function_version: 'v1' })).toBe(SEARCH_V1)
  expect(searchFunction({ search_function_version: 'v3' })).toBe(SEARCH_V1)
  expect(searchFunction({ search_function_version: 'v2' })).toBe(SEARCH_V2)
  expect(searchFunction({ search_function_version: 'V2' })).toBe(SEARCH_V2)
  expect(SEARCH_V1).toBe('portal_course_search_v1')
  expect(SEARCH_V2).toBe('portal_course_search_v2')
})

test('a v2 reply: exact first, alternatives apart with their unmet filters, statement, sorts, removed kinds', async () => {
  const { normaliseReply, SEARCH_V2 } = await S()
  const r = normaliseReply({
    understood: [{ key: 'city', label: 'Sydney', kind: 'constraint', removable: true, from: 'Sydne', corrected: true }],
    unresolved: [],
    exact: [card('a', 'Bachelor of Nursing')], exact_total: 3,
    alternatives: [{ course: card('b', 'Bachelor of Nursing (Honours)'), unmet: [{ key: 'intake', text: 'no July intake' }, { key: 'budget', text: 'A$42,500 a year, over A$40,000' }], group: 'intake' }],
    alternatives_total: 4, statement: '3 Bachelor of Nursing courses in Sydney under A$40,000 a year with a July intake.',
    sort: 'best', sorts: ['best', 'fee_asc', { code: 'next_intake' }], removed_kinds: ['email', 'phone'],
  }, SEARCH_V2)
  expect(r.version).toBe('v2')
  expect(r.exact.map((c) => c.course_id)).toEqual(['a'])
  expect(r.exactTotal).toBe(3)
  expect(r.alternatives.map((c) => c.course_id)).toEqual(['b'])
  expect(r.alternatives[0].unmet).toEqual(['no July intake', 'A$42,500 a year, over A$40,000'])
  expect(r.alternatives[0].miss_text).toBe('Misses: no July intake; A$42,500 a year, over A$40,000')
  expect(r.alternativesTotal).toBe(4)
  expect(r.alternativesOpen).toBe(false)   // D-PUX-6: collapsed by default
  expect(r.statement).toMatch(/^3 Bachelor of Nursing courses in Sydney/)
  expect(r.sorts.map((s) => s.label)).toEqual(['Best match', 'Fee, lowest first', 'Next intake'])
  expect(r.removedKinds).toEqual(['email', 'phone'])
})

test('a v1 reply (rollback) is shown the same way: near misses become labelled alternatives', async () => {
  const { normaliseReply, SEARCH_V1, SEARCH_V2 } = await S()
  const v1 = { understood: [{ key: 'budget', label: 'Under A$40,000 a year', removable: true }], exact: [card('a', 'Bachelor of Nursing')], total: 1,
    near_misses: [{ course: card('b', 'Bachelor of Midwifery'), misses: 'budget' }, { ...card('c', 'Diploma of Nursing'), miss_text: 'Misses: level' }] }
  const r = normaliseReply(v1, SEARCH_V1)
  expect(r.version).toBe('v1')
  expect(r.alternatives.map((c) => [c.course_id, c.miss_text])).toEqual([['b', 'Misses: Under A$40,000 a year'], ['c', 'Misses: level']])
  expect(r.statement).toBe('')
  expect(r.sorts).toEqual([])
  expect(r.removedKinds).toEqual([])
  // a v1-shaped reply read while the setting says v2 (for example during a rollback) still renders
  expect(normaliseReply(v1, SEARCH_V2).alternatives).toHaveLength(2)
  expect(normaliseReply(null, SEARCH_V2)).toBe(null)
})

test('spelling corrections and unresolved words are shown as the database sends them, never guessed', async () => {
  const { chipLabel, unresolvedText } = await S()
  expect(chipLabel({ label: 'Sydney', from: 'Sydne', corrected: true })).toBe('Sydney (you typed Sydne)')
  expect(chipLabel({ label: 'Sydney', from: 'sydney', corrected: true })).toBe('Sydney')
  expect(chipLabel({ label: 'Nursing' })).toBe('Nursing')
  expect(unresolvedText({ word: 'Newport', options: [{ label: 'Newport, Victoria' }, { label: 'Newport, New South Wales' }] }))
    .toBe('We could not tell what “Newport” means: did you mean Newport, Victoria or Newport, New South Wales?')
  expect(unresolvedText({ text: 'Which Richmond did you mean?' })).toBe('Which Richmond did you mean?')
})

test('U-S6C-NOTICE: the screen shows the fixed line when removed_kinds is not empty, and never echoes what was removed', async () => {
  const { PERSONAL_DETAILS_NOTICE } = await S()
  expect(PERSONAL_DETAILS_NOTICE).toBe('We left out something that looked like personal details.')
  expect(courses).toContain('{r && !state.loading && r.removedKinds.length > 0 && <p className="notice" role="status">{PERSONAL_DETAILS_NOTICE}</p>}')
  expect(courses).not.toMatch(/removedKinds\.(join|map)/)
})

test('D-PUX-6 on screen: one collapsed "Not exact matches" group, the sort only sent to v2, the sort kept in the address', () => {
  expect(courses).toContain('<details className="altbox" open={r.alternativesOpen}>')
  expect(courses).toContain('Not exact matches')
  expect(courses).toContain("const sortArg = fn === SEARCH_V2 && sort ? { sort } : {}  // v1 takes no sort")
  expect(courses).toContain("if (parts.sort) u.set('sort', parts.sort)")
  expect(courses).toContain('onChange={e => chooseSort(e.target.value)}')
  // nothing about which courses match is decided on the screen
  expect(courses).not.toMatch(/topic_score\s*[<>]=?\s*0\.\d/)
})

test('§4.5 rules 2 and 3 (s1475 follow-up): alternatives under their group headings in the database order; each card says what it does not meet', async () => {
  const { normaliseReply, groupAlternatives, unresolvedText, SEARCH_V2 } = await S()
  const r = normaliseReply({ exact: [], exact_total: 0, alternatives: [
    { course: card('x', 'Bachelor of Nursing'), unmet: [{ key: 'budget', text: 'A$42,500 a year, over A$40,000' }], group: 'budget' },
    { course: card('y', 'Bachelor of Nursing (Graduate Entry)'), unmet: [{ key: 'intake_month', text: 'No July intake (Mar 2027)' }], group: 'intake_month' },
    { course: card('z', 'Bachelor of Midwifery'), unmet: [{ key: 'city', text: 'Wollongong, not Sydney' }], group: 'city' }],
    alternatives_total: 3, alternative_groups: [{ key: 'intake_month', label: 'Misses the July intake', count: 1 }, { key: 'budget', label: 'Over budget', count: 1 }], ranking: 'meaning' }, SEARCH_V2)
  const g = groupAlternatives(r.alternatives, r.groups)
  expect(g.map((x) => [x.label, x.items.map((c) => c.course_id)])).toEqual([['Misses the July intake', ['y']], ['Over budget', ['x']], ['Other courses that miss a filter', ['z']]])
  expect(groupAlternatives(r.alternatives, [])).toHaveLength(1)
  expect(r.ranking).toBe('meaning')
  expect(unresolvedText({ word: 'sydnee', candidates: [{ key: 'city', value: 'sydney' }, { key: 'city', value: 'sydenham' }] })).toBe('We could not tell what “sydnee” means: did you mean Sydney or Sydenham?')  // amended by s1477: candidate values shown in title case
  expect(courses).toContain('{near && Array.isArray(c.unmet) && c.unmet.length > 0 && <ul className="unmet">{c.unmet.map(u => <li key={u}>Does not meet: {u}</li>)}</ul>}')
  expect(courses).toContain('Not exact matches: <strong>{r.alternativesTotal}</strong>')
  expect(courses).toContain('{groupAlternatives(near, r.groups).map(g => (')
})

