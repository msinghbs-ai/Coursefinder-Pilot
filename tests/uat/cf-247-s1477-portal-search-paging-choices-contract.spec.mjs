// Guards: CF-247 s1477 (PC-20261130-WEEKEND-24X7-DELIVERY; S1-Portal-UX-Search design §4.4 and §4.5 rule 5, board P2A-4; S2-Build s1483 reply: unresolved[].candidates[], offset and page_size): an unclear word is offered as the database's candidates and choosing one replaces only that word (whole word, any case); exact matches from search v2 page by offset with Show more, and v1 keeps its "Showing the best" line. The browser proof is in s1476.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const S = () => import('../../portal/src/lib/search.js')
const courses = fs.readFileSync('portal/src/screens/Courses.jsx', 'utf8')

test('resolveChoice replaces only the unclear whole word, keeps the rest as typed', async () => {
  const { resolveChoice, unresolvedChoices, titleCase } = await S()
  expect(resolveChoice('Bachelor of Nursing sydnee under 40k', 'sydnee', 'sydney')).toBe('Bachelor of Nursing Sydney under 40k')
  expect(resolveChoice('Nursing in SYDNEE', 'sydnee', 'sydenham')).toBe('Nursing in Sydenham')
  expect(resolveChoice('Nursing in Sydneeside', 'sydnee', 'sydney')).toBe('Nursing in Sydneeside Sydney')   // not a whole word: appended, never cut
  expect(resolveChoice('IT (sydnee)', 'sydnee', 'north sydney')).toBe('IT (North Sydney)')
  expect(unresolvedChoices({ word: 'sydnee', candidates: [{ key: 'city', value: 'sydney' }, { key: 'city', value: 'north sydney' }] })).toEqual([{ value: 'sydney', label: 'Sydney' }, { value: 'north sydney', label: 'North Sydney' }])
  expect(unresolvedChoices({ text: 'Which Richmond?' })).toEqual([])
  expect(titleCase('north sydney')).toBe('North Sydney')
})

test('paging: only v2 pages, by offset, while the reply says there are more', async () => {
  const { canShowMore, normaliseReply, SEARCH_V1, SEARCH_V2 } = await S()
  const v2 = normaliseReply({ exact: [{ course_id: 'a' }], exact_total: 3, alternatives: [], statement: 's' }, SEARCH_V2)
  expect(canShowMore(v2, 1)).toBe(true)
  expect(canShowMore(v2, 3)).toBe(false)
  const v1 = normaliseReply({ exact: [{ course_id: 'a' }], total: 3, near_misses: [] }, SEARCH_V1)
  expect(canShowMore(v1, 1)).toBe(false)
  expect(courses).toContain('...sortArg, offset: exact.length } })')
  expect(courses).toContain('!canShowMore(r, exact.length) && <p className="muted small">Showing the best {exact.length}.')
  expect(courses).toContain("onClick={() => choose(u, c.value)}>{c.label}</button>")
})
