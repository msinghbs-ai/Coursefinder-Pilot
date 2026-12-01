// Guards: CF-247 s1480 (S2-Portal-UI, Platform Admin Portal UI separation 1 Dec 2026, PC-20261201-NO-CI-CHURN; FB-3.3-01 "compare selections not kept"; FB-3.5-01 residual): the saved courses ticked for comparison are kept in the browser tab across screens and reloads (never sent to the server), trimmed only once the saved list has loaded, and capped by the database's compare_courses_max (G2); the comparison is reachable from the shortlist, each course can be taken out of it, and it shows the national course code; the Course details campus list shows a city stored in capitals in title case, like the cards; the card buttons sit along the bottom of each card. Portal code only: no migration, RPC or setting changes.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const read = p => fs.readFileSync(p, 'utf8')
const memory = () => { const m = new Map(); return { getItem: k => (m.has(k) ? m.get(k) : null), setItem: (k, v) => m.set(k, String(v)), m } }

test('compare store: reads what it wrote, survives a blocked or corrupt store, keeps only saved courses, never passes the limit', async () => {
  const { makeCompare } = await import('../../portal/src/lib/compare.js')
  const s = memory(), c = makeCompare(s)
  expect(c.read()).toEqual([])
  c.write(['a', 'b'])
  expect(makeCompare(s).read()).toEqual(['a', 'b'])                 // a new screen in the same tab sees the same ticks
  s.m.set('studysearch-portal-compare', '{not json')
  expect(c.read()).toEqual([])
  s.m.set('studysearch-portal-compare', JSON.stringify(['a', 7, '', null, 'b']))
  expect(c.read()).toEqual(['a', 'b'])
  const blocked = makeCompare({ getItem: () => { throw new Error('blocked') }, setItem: () => { throw new Error('blocked') } })
  expect(blocked.read()).toEqual([])
  expect(() => blocked.write(['a'])).not.toThrow()
  expect(c.keep(['a', 'gone', 'b', 'c'], new Set(['a', 'b', 'c']), 2)).toEqual(['a', 'b'])
  expect(c.keep(['a', 'b'], new Set(['a', 'b']), 0)).toEqual(['a', 'b'])   // limit not loaded yet: nothing trimmed for it
  expect(c.flip(['a'], 'b', 2)).toEqual(['a', 'b'])
  expect(c.flip(['a', 'b'], 'c', 2)).toEqual(['a', 'b'])              // at the limit, a new tick is refused
  expect(c.flip(['a', 'b'], 'a', 2)).toEqual(['b'])
})

test('Saved courses: ticks start from the tab store, are trimmed only after the list loads, and are written back', () => {
  const src = read('portal/src/screens/Saved.jsx')
  expect(src).toMatch(/useState\(\(\) => compareStore\.read\(\)\)/)
  expect(src).toMatch(/if \(!saved\.loading && !saved\.error\) setPicked\(p => compareStore\.keep\(p, saved\.ids, max\)\)/)
  expect(src).toMatch(/useEffect\(\(\) => \{ compareStore\.write\(picked\) \}, \[picked\]\)/)
  expect(src).toMatch(/const flip = id => setPicked\(p => compareStore\.flip\(p, id, max\)\)/)
  expect(src).toMatch(/const max = saved\.compareMax/)                // still the database limit (s1147)
  expect(read('portal/src/lib/compare.js')).not.toMatch(/rpc\(|supabase/)   // never sent to the server
})

test('Saved courses: the compare bar, See the comparison, Take out, Clear ticks and the course code row', () => {
  const src = read('portal/src/screens/Saved.jsx')
  expect(src).toMatch(/className="notice compare-bar" role="status"/)
  expect(src).toMatch(/See the comparison/)
  expect(src).toMatch(/Clear ticks/)
  expect(src).toMatch(/id="compare-table" tabIndex=\{-1\}/)
  expect(src).toMatch(/aria-label=\{`Take \$\{c\.title\} out of the comparison`\}/)
  expect(src).toMatch(/\['Course code', c => <strong>\{c\.regulator\?\.code \? `\$\{c\.regulator\.label\} \$\{c\.regulator\.code\}` : \(c\.course_code \|\| NOT_RECORDED\)\}<\/strong>\]/)
  expect(src).not.toMatch(/in the next release/)                       // no promise of future work on the screen
  // the hash router owns location.hash, so the jump is a scroll, never an in-page anchor link
  expect(src).not.toMatch(/href="#compare-table"/)
})

test('Course details: campus cities go through cityText; card buttons pinned to the card bottom; sticky comparison labels', () => {
  expect(read('portal/src/components/CourseDetails.jsx')).toMatch(/\[cityText\(k\.city\), stateShort\(k\.state_code\)\]/)
  const css = read('portal/src/styles.css')
  expect(css).toMatch(/\.card-grid > \.card\.course \{ display:flex; flex-direction:column; gap:\.8rem \} \.card-grid > \.card\.course > \.actions:last-child \{ margin-top:auto \}/)
  expect(css).toMatch(/\.compare tbody th, \.compare thead th\.corner \{ position:sticky; left:0/)
})
