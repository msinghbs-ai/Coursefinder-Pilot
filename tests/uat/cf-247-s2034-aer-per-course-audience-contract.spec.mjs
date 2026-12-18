// Guards: CF-247 s2034 Engine-AERPerCourseAudience (Platform Admin approval by name, 18 Dec 2026, PC-V743-AU53-23, Admin #3664): aer.heading_sections gains optional roles, each off unless named: audience=per_course binds every page to its own international view (international_marker=; domestic_marker= refuses a domestic-only page; both is ambiguous; neither is unproved), edition= refuses an old edition, boundaries=unique refuses a page printing a start or stop heading twice; an existing mapping reads exactly as before; rows still go to Layer 4; no phrase in reader code
// s2036: markers and the edition count only in the entry context, so the fixtures name marker_lines for the lines printed before the block.
// The headings and phrases below are fixtures (what an operator sets as rule rows), never reader code.
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'

const M = fs.readFileSync('supabase/migrations/20261217183100_cf247_s2034_aer_per_course_audience.sql', 'utf8')
const READER = fs.readFileSync('supabase/functions/coverage-sweep/aer-table-map.ts', 'utf8')
const base = { shape: 'heading_section', section: { start: ['Entry requirements'], stop: ['How to apply'], kinds: [{ kind: 'prior_qualification', contains: ['bachelor degree'] }] } }
const page = (extra) => ['Course page', ...extra, 'Entry requirements', 'A bachelor degree in any field', 'How to apply', 'Apply now'].join('\n')
const CASES = {
  unchanged: [base, page([])],
  intl: [{ ...base, marker_lines: 2, audience: 'per_course', international_marker: ['Available to international students: Yes'] }, page(['Available to international students: Yes'])],
  unproved: [{ ...base, marker_lines: 2, audience: 'per_course', international_marker: ['Available to international students: Yes'] }, page(['Available to international students: No'])],
  domestic: [{ ...base, marker_lines: 2, audience: 'per_course', international_marker: ['International students'], domestic_marker: ['Australian citizens only'] }, page(['Australian citizens only'])],
  ambiguous: [{ ...base, marker_lines: 2, audience: 'per_course', international_marker: ['International students'], domestic_marker: ['Australian citizens only'] }, page(['International students', 'Australian citizens only'])],
  domesticAll: [{ ...base, marker_lines: 2, audience: 'all', domestic_marker: ['Australian citizens only'] }, page(['Australian citizens only'])],
  stale: [{ ...base, marker_lines: 2, edition: ['Handbook 2027'] }, page(['Handbook 2025'])],
  edition: [{ ...base, marker_lines: 2, edition: ['Handbook 2027'] }, page(['Handbook 2027'])],
  twice: [{ ...base, boundaries: 'unique' }, page(['Entry requirements', 'Something else'])],
  once: [{ ...base, boundaries: 'unique' }, page([])],
  noMarker: [{ ...base, audience: 'per_course' }, page([])],
}
function run() {
  const dir = fs.mkdtempSync('/tmp/s2034-')
  fs.writeFileSync(`${dir}/c.json`, JSON.stringify(CASES))
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerHeadingSectionRead, aerTableMappingProblem } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
import fs from "node:fs";
const cases = JSON.parse(fs.readFileSync("${dir}/c.json", "utf8")); const out: any = {};
for (const [k, [m, text]] of Object.entries(cases) as any) { const r = aerHeadingSectionRead(text, m); out[k] = { problem: aerTableMappingProblem(m), rows: r.answer.rows.length, audience: r.answer.rows[0]?.audience ?? null, reason: r.reason } }
console.log(JSON.stringify(out));`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  return JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
}

test('s2034: per-course audience, edition and boundaries; existing mappings unchanged', () => {
  const r = run()
  expect(r.unchanged).toMatchObject({ problem: null, rows: 1, audience: 'all', reason: null })
  expect(r.intl).toMatchObject({ problem: null, rows: 1, audience: 'international' })
  expect(r.unproved).toMatchObject({ rows: 0, reason: 'audience_unproved' })
  expect(r.domestic).toMatchObject({ rows: 0, reason: 'audience_domestic_only' })
  expect(r.ambiguous).toMatchObject({ rows: 0, reason: 'audience_ambiguous' })
  expect(r.domesticAll).toMatchObject({ rows: 0, reason: 'audience_domestic_only' })
  expect(r.stale).toMatchObject({ rows: 0, reason: 'edition_unproved' })
  expect(r.edition).toMatchObject({ rows: 1 })
  expect(r.twice).toMatchObject({ rows: 0, reason: 'section_boundaries_ambiguous' })
  expect(r.once).toMatchObject({ rows: 1 })
  expect(r.noMarker.problem).toBe('audience per_course needs international_marker phrases')
})

test('s2034: the database reads the same roles; guarded edits; no phrase in code', () => {
  for (const s of ["'international_marker', (select jsonb_agg(v order by o) from x where r = 'international_marker')", "'per_course'",
                   "audience per_course needs international_marker phrases", "international_marker|domestic_marker|edition|boundaries|kind:[a-z_]+",
                   "if md <> '762704ece194f765ef28c9a2c3bbc95c'", "if md <> 'f0674abee907d9e574fd2484d3297424'", "if md <> 'cc30506c04cc7f994be43ad73f1823f6'"]) expect(M).toContain(s)
  const block = READER.slice(READER.indexOf('// CF-247 s2034 Engine-AERPerCourseAudience: page-level proofs'), READER.indexOf('  const seen = new Set<string>(), used: string[] = [];'))
  expect(block).not.toMatch(/international students|citizen|handbook|\b20\d\d\b/i)
  expect(M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')).not.toMatch(/drop |delete from|cron\.schedule|https?:\/\//i)
})
