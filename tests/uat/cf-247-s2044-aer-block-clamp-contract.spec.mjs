// Guards: CF-247 s2044 Engine-AERPerCourseAudience (Platform Admin approval by name, #3664; PC-V743-ACCEPT-2020 negatives): a block's marker lookback stops at the previous block's close, so an edition or marker printed in one block never proves another; per_course refuses nested starts in one block even without unique; the adjacent scoped positive and pathway mappings outside per_course read as before
// The headings and phrases below are fixtures (what an operator sets as rule rows), never reader code.
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'

const base = { shape: 'heading_section', section: { start: ['Entry requirements'], stop: ['How to apply'], kinds: [{ kind: 'prior_qualification', contains: ['bachelor degree'] }] } }
const per = (extra = {}, section = {}) => ({ ...base, section: { ...base.section, ...section }, audience: 'per_course', international_marker: ['International students'], ...extra })
const J = (a) => a.join('\n')
const CASES = {
  // PC #3699 (1): two blocks, marker_lines=4, edition printed only in block 1: must not prove block 2
  editionLookback: [{ ...base, edition: ['Handbook 2027'], marker_lines: 4 }, J(['Entry requirements', 'Handbook 2027', 'A bachelor degree in science', 'How to apply', 'Entry requirements', 'A bachelor degree in arts', 'How to apply'])],
  // PC #3699 (2): per_course, nested prefix starts without unique
  perCourseNested: [{ ...base, audience: 'per_course', international_marker: ['International students'], section: { ...base.section, start_prefix: ['Entry requirements for'] } },
                    J(['International students', 'Entry requirements for domestic', 'A bachelor degree in science', 'Entry requirements for international', 'A bachelor degree in arts', 'How to apply'])],
  // adjacent scoped positives
  editionBoth: [{ ...base, edition: ['Handbook 2027'], marker_lines: 4 }, J(['Entry requirements', 'Handbook 2027', 'A bachelor degree in science', 'How to apply', 'Entry requirements', 'Handbook 2027', 'A bachelor degree in arts', 'How to apply'])],
  lookbackSingle: [per({ marker_lines: 2 }), J(['Home', 'International students', 'Entry requirements', 'A bachelor degree in any field', 'How to apply'])],
  pathwaysOutsidePerCourse: [{ ...base, section: { ...base.section, start_prefix: ['Entry requirements for'] } },
                             J(['Entry requirements for domestic', 'A bachelor degree in science', 'Entry requirements for international', 'A bachelor degree in arts', 'How to apply'])],
}
function run() {
  const dir = fs.mkdtempSync('/tmp/s2044-')
  fs.writeFileSync(`${dir}/c.json`, JSON.stringify(CASES))
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerHeadingSectionRead } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
import fs from "node:fs";
const cases = JSON.parse(fs.readFileSync("${dir}/c.json", "utf8")); const out: any = {};
for (const [k, [m, text]] of Object.entries(cases) as any) { const r = aerHeadingSectionRead(text, m); out[k] = { rows: r.answer.rows.length, audiences: r.answer.rows.map((x: any) => x.audience), reason: r.reason } }
console.log(JSON.stringify(out));`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  return JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
}

test('s2044: lookback clamped at the previous block; per_course refuses nested starts; scoped positives hold', () => {
  const r = run()
  expect(r.editionLookback).toMatchObject({ rows: 0, reason: 'edition_unproved' })
  expect(r.perCourseNested).toMatchObject({ rows: 0, reason: 'audience_multiple_blocks' })
  expect(r.editionBoth.rows).toBe(2)
  expect(r.lookbackSingle).toMatchObject({ rows: 1, audiences: ['international'] })
  expect(r.pathwaysOutsidePerCourse.rows).toBe(2)
})
