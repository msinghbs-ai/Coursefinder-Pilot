// Guards: CF-247 s1779 (COORD-20261207-399, -411): one printed cell listing several qualifications each with its own minimum ("X: ... OR, Y: ...") is read as one row per qualification (label_by_level and pdf_rows); with an AER v2 mapping, the reader container hands the job's international qualifications to entryMatrixParsed, so a mapped row of a recognised qualification with no country (Federation "Global" GCE A Levels) is kept as a qualification row, not dropped as unknown_country
// CF-247 s1779. cloudflare/reader-burst/container/server.ts (no migration)
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'  // gold1-fix item 10: the AER minimum patterns are reader rules; the specs read with today's values

const SV = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')

test('both mapping branches pass the qualifications to the parser', () => {
  expect(SV).toContain('{ ...(quals.length ? { qualifications: quals } : {}), ...(opts0.parse || {}) }')
  expect(SV).toContain('{ ...(j.mapping && quals.length ? { qualifications: quals } : {}), ...(opts.parse || {}) }')
})

test('a country-less GCE A Levels row becomes a qualification row when the parser has the qualifications', () => {
  const dir = fs.mkdtempSync('/tmp/s1779-')
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerPdfRowsRead } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
import { entryMatrixParsed } from "${process.cwd()}/supabase/functions/coverage-sweep/entry.ts";
const quals = [{ code: "GCE_A", aliases: ["gce a levels", "advanced level"] }];
const t = ["| COUNTRY | Undergraduate Entry |", "| --- | --- |", "| COUNTRY: Global | Undergraduate Entry: GCE A Levels with an average of 65% |"].join("\\n");
const m = aerPdfRowsRead(t, [], { shape: "pdf_rows", country: { from: "column", header: "COUNTRY" }, levels: [{ header_contains: "Undergraduate Entry", study_level: "Undergraduate Entry" }] } as any, [] as any, quals);
const p = entryMatrixParsed(m.answer, m.text, Object.assign([], { forms: [] }) as any, { qualifications: quals });
console.log(JSON.stringify({ rows: p.rows.length, q: p.qualification_rows.map((x: any) => [x.qualification_code, x.min_value]), dropped: p.dropped.map((d: any) => d.reason) }));`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  const got = JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
  expect(got.q).toEqual([['GCE_A', 65]])
  expect(got.rows).toBe(0)
  expect(got.dropped).toEqual([])
})

test('a cell listing several qualifications with their own minimums becomes one row per qualification', () => {
  const dir = fs.mkdtempSync('/tmp/s1779b-')
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerCellPieces } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
console.log(JSON.stringify([
  aerCellPieces("CBSE/CISCE: Minimum 60% average in best 4 academic subjects (including English). OR, Higher Secondary Certificate/State Boards: Minimum 65% average. OR, Punjab/Haryana: Minimum 75% average."),
  aerCellPieces("Nepalese Higher Secondary Certificate with average grade 65% (Pre 2018). or National Examination Board (NEB) (post 2018) Certificate with GPA 2.8."),
  aerCellPieces("Completion of CBSE or CISCE with 65%")]));`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  const got = JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
  expect(got[0]).toHaveLength(3)
  expect(got[0][2]).toBe('Punjab/Haryana: Minimum 75% average.')
  expect(got[1]).toHaveLength(2)
  expect(got[2]).toEqual(['Completion of CBSE or CISCE with 65%'])
})
