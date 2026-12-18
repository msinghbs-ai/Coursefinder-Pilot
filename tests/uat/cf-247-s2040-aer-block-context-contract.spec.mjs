// Guards: CF-247 s2040 Engine-AERPerCourseAudience block context (Platform Admin approval by name, #3664; PC-V743-ACCEPT-1825 and -1922 negatives): audience and edition markers are judged in the parser's own block, bounded at its stop or its max_lines cut, and never shared across blocks; per_course with two entry blocks refuses; boundaries=unique refuses nested start headings in one block; existing mappings read as before
// The headings and phrases below are fixtures (what an operator sets as rule rows), never reader code.
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'

const base = { shape: 'heading_section', section: { start: ['Entry requirements'], stop: ['How to apply'], kinds: [{ kind: 'prior_qualification', contains: ['bachelor degree'] }] } }
const per = (extra = {}, section = {}) => ({ ...base, section: { ...base.section, ...section }, audience: 'per_course', international_marker: ['International students'], ...extra })
const J = (a) => a.join('\n')
const CASES = {
  // PC #3682 (1): two blocks, marker in the first only: must not mark the second block international
  crossBlock: [per(), J(['Entry requirements', 'International students', 'A bachelor degree in science', 'How to apply', 'Entry requirements', 'A bachelor degree in arts', 'How to apply'])],
  // PC #3682 (2): max_lines=1; the marker comes after the parser has closed the block
  maxLines: [per({}, { max_lines: 1 }), J(['Entry requirements', 'A bachelor degree in any field', 'Other text', 'International students'])],
  // PC #3682 (3) / #1922: nested distinct prefix starts under unique, one stop
  nested: [{ ...base, boundaries: 'unique', section: { ...base.section, start: ['Entry requirements'], start_prefix: ['Entry requirements for'] } },
           J(['Entry requirements for domestic', 'A bachelor degree in science', 'Entry requirements for international', 'A bachelor degree in arts', 'How to apply'])],
  // positives
  single: [per(), J(['Home', 'Entry requirements', 'International students', 'A bachelor degree in any field', 'How to apply'])],
  maxInside: [per({}, { max_lines: 2 }), J(['Entry requirements', 'International students', 'A bachelor degree in any field', 'Other text'])],
  nestedNoUnique: [{ ...base, section: { ...base.section, start_prefix: ['Entry requirements for'] } },
                   J(['Entry requirements for domestic', 'A bachelor degree in science', 'Entry requirements for international', 'A bachelor degree in arts', 'How to apply'])],
  editionEach: [{ ...base, edition: ['Handbook 2027'] }, J(['Entry requirements', 'Handbook 2027', 'A bachelor degree in science', 'How to apply', 'Entry requirements', 'A bachelor degree in arts', 'How to apply'])],
  unchanged: [base, J(['Entry requirements', 'A bachelor degree in any field', 'How to apply'])],
}
function run() {
  const dir = fs.mkdtempSync('/tmp/s2040-')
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

test('s2040: the three PC negatives refuse; scoped positives and existing behaviour hold', () => {
  const r = run()
  expect(r.crossBlock).toMatchObject({ rows: 0, reason: 'audience_multiple_blocks' })
  expect(r.maxLines).toMatchObject({ rows: 0, reason: 'audience_unproved' })
  expect(r.nested).toMatchObject({ rows: 0, reason: 'section_boundaries_ambiguous' })
  expect(r.single).toMatchObject({ rows: 1, audiences: ['international'] })
  expect(r.maxInside).toMatchObject({ rows: 1, audiences: ['international'] })
  expect(r.nestedNoUnique.rows).toBe(2)              // without unique, the existing pathway reading is unchanged
  expect(r.editionEach).toMatchObject({ rows: 0, reason: 'edition_unproved' })  // the second block does not print the edition
  expect(r.unchanged).toMatchObject({ rows: 1, audiences: ['all'], reason: null })
})
