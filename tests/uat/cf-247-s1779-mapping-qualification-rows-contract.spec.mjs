// Guards: CF-247 s1779 (COORD-20261207-399): with an AER v2 mapping, the reader container hands the job's international qualifications to entryMatrixParsed, so a mapped row of a recognised qualification with no country (Federation "Global" GCE A Levels) is kept as a qualification row, not dropped as unknown_country
// CF-247 s1779. cloudflare/reader-burst/container/server.ts (no migration)
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'

const SV = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')

test('both mapping branches pass the qualifications to the parser', () => {
  expect(SV).toContain('{ ...(quals.length ? { qualifications: quals } : {}), ...(opts0.parse || {}) }')
  expect(SV).toContain('{ ...(j.mapping && quals.length ? { qualifications: quals } : {}), ...(opts.parse || {}) }')
})

test('a country-less GCE A Levels row becomes a qualification row when the parser has the qualifications', () => {
  const dir = fs.mkdtempSync('/tmp/s1779-')
  fs.writeFileSync(`${dir}/t.ts`, `import { aerPdfRowsRead } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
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
