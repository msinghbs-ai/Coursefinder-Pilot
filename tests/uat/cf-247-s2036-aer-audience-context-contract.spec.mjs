// Guards: CF-247 s2036 Engine-AERPerCourseAudience correction (Platform Admin approval by name, #3664; PC-V743-ACCEPT-1812, PC-V743-AU53-26): international and domestic markers and the edition count only in the entry block's own context (its lines and marker_lines lines before it), never navigation, footers or another offering's text; boundaries=unique uses the parser's own start and stop predicates, so prefix stops count; a valid exact-scoped view still reads; existing mappings unchanged
// The headings and phrases below are fixtures (what an operator sets as rule rows), never reader code.
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'

const M = fs.readFileSync('supabase/migrations/20261217183400_cf247_s2036_aer_audience_context.sql', 'utf8')
const base = { shape: 'heading_section', section: { start: ['Entry requirements'], stop: ['How to apply'], kinds: [{ kind: 'prior_qualification', contains: ['bachelor degree'] }] } }
const per = (extra = {}) => ({ ...base, audience: 'per_course', international_marker: ['International students'], ...extra })
const CASES = {
  // PC #3669 negative 1: a navigation marker outside the entry context, a domestic course view
  navigation: [per(), ['Home', 'International students', 'Domestic course view', 'Entry requirements', 'A bachelor degree in any field', 'How to apply'].join('\n')],
  // the same marker printed inside the block proves the view
  inBlock: [per(), ['Home', 'Entry requirements', 'International students', 'A bachelor degree in any field', 'How to apply'].join('\n')],
  // marker_lines lets a heading-adjacent line count, and only that many lines
  near: [per({ marker_lines: 1 }), ['Footer', 'International students', 'Entry requirements', 'A bachelor degree in any field', 'How to apply'].join('\n')],
  far: [per({ marker_lines: 1 }), ['International students', 'Something else', 'Entry requirements', 'A bachelor degree in any field', 'How to apply'].join('\n')],
  // PC #3669 negative 2: two prefix-stop headings
  prefixStops: [{ ...base, boundaries: 'unique' }, ['Entry requirements', 'A bachelor degree in any field', 'How to apply domestic', 'How to apply international'].join('\n')],
  exactStops: [{ ...base, boundaries: 'unique' }, ['Entry requirements', 'A bachelor degree in any field', 'How to apply', 'How to apply'].join('\n')],
  twoBlocks: [{ ...base, boundaries: 'unique' }, ['Entry requirements', 'A bachelor degree in any field', 'How to apply', 'Entry requirements', 'A bachelor degree in arts', 'Other'].join('\n')],
  startTwice: [{ ...base, boundaries: 'unique' }, ['Entry requirements', 'Entry requirements', 'A bachelor degree in any field', 'How to apply'].join('\n')],
  oneBlock: [{ ...base, boundaries: 'unique' }, ['Entry requirements', 'A bachelor degree in any field', 'How to apply'].join('\n')],
  editionFooter: [{ ...base, edition: ['Handbook 2027'] }, ['Entry requirements', 'A bachelor degree in any field', 'How to apply', 'Handbook 2027'].join('\n')],
  editionNear: [{ ...base, edition: ['Handbook 2027'], marker_lines: 1 }, ['Handbook 2027', 'Entry requirements', 'A bachelor degree in any field', 'How to apply'].join('\n')],
  domesticElsewhere: [per(), ['Entry requirements', 'International students', 'A bachelor degree in any field', 'How to apply', 'Domestic students apply via the state centre'].join('\n')],
  unchanged: [base, ['Entry requirements', 'A bachelor degree in any field', 'How to apply'].join('\n')],
  badLines: [{ ...base, marker_lines: 21 }, 'x'],
}
function run() {
  const dir = fs.mkdtempSync('/tmp/s2036-')
  fs.writeFileSync(`${dir}/c.json`, JSON.stringify(CASES))
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerHeadingSectionRead, aerTableMappingProblem } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
import fs from "node:fs";
const cases = JSON.parse(fs.readFileSync("${dir}/c.json", "utf8")); const out: any = {};
for (const [k, [m, text]] of Object.entries(cases) as any) { const r = aerHeadingSectionRead(text, { ...m, domestic_marker: m.domestic_marker }); out[k] = { problem: aerTableMappingProblem(m), rows: r.answer.rows.length, audience: r.answer.rows[0]?.audience ?? null, reason: r.reason } }
console.log(JSON.stringify(out));`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  return JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
}

test('s2036: markers and edition only in the entry context; parser predicates for uniqueness', () => {
  const r = run()
  expect(r.navigation).toMatchObject({ rows: 0, reason: 'audience_unproved' })
  expect(r.inBlock).toMatchObject({ rows: 1, audience: 'international' })
  expect(r.near).toMatchObject({ rows: 1, audience: 'international' })
  expect(r.far).toMatchObject({ rows: 0, reason: 'audience_unproved' })
  expect(r.prefixStops).toMatchObject({ rows: 0, reason: 'section_boundaries_ambiguous' })
  expect(r.exactStops).toMatchObject({ rows: 0, reason: 'section_boundaries_ambiguous' })
  expect(r.twoBlocks).toMatchObject({ rows: 0, reason: 'section_boundaries_ambiguous' })
  expect(r.startTwice).toMatchObject({ rows: 0, reason: 'section_boundaries_ambiguous' })
  expect(r.oneBlock).toMatchObject({ rows: 1 })
  expect(r.editionFooter).toMatchObject({ rows: 0, reason: 'edition_unproved' })
  expect(r.editionNear).toMatchObject({ rows: 1 })
  expect(r.domesticElsewhere).toMatchObject({ rows: 1, audience: 'international' })
  expect(r.unchanged).toMatchObject({ problem: null, rows: 1, audience: 'all', reason: null })
  expect(r.badLines.problem).toBe('marker_lines is 0 to 20')
})

test('s2036: the database learns marker_lines through guarded edits; no phrase in code', () => {
  for (const s of ["'975f3ec1849ea40bbc5fdd87257d5f00'", "'51e0dcf34ef834a6a3f78661c8f61685'", "'c62ae915b2a2050bfc73fef92eb5eabe'", "international_marker|domestic_marker|edition|boundaries|marker_lines|kind:[a-z_]+",
                   "'marker_lines is 0 to 20'"]) expect(M).toContain(s)
  expect(M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')).not.toMatch(/drop |delete from|cron\.schedule|https?:\/\//i)
})
