// Guards: CF-247 s1774 (COORD-20261207-399): the AER v2 mapping reader reads country heading panels (heading_panels): one row per printed requirement line under a "<Country> <panel_heading>" heading inside a mapped section, quoted exactly as printed, at the section's study level; an unknown heading is a named drop; other sections are not read; the save function accepts the shape only with sections and panel_heading
// CF-247 s1774. supabase/migrations/20261213230000_cf247_s1774_aer_heading_panels.sql and supabase/functions/coverage-sweep/aer-table-map.ts
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'  // gold1-fix item 10: the AER minimum patterns are reader rules; the specs read with today's values

const M = fs.readFileSync('supabase/migrations/20261213230000_cf247_s1774_aer_heading_panels.sql', 'utf8')
const R = fs.readFileSync('supabase/functions/coverage-sweep/aer-table-map.ts', 'utf8')

test('the reader reads country panels, quoting each line as printed, only in the mapped section', () => {
  const dir = fs.mkdtempSync('/tmp/s1774-')
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerTableMapRead } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
const refs = [["AU","AUS","Australia"],["IN","IND","India"],["NP","NPL","Nepal"]].map(([a2,a3,name]) => ({ a2, a3, name, official: null }));
const html = '<h2>Undergraduate entry requirements</h2><h3>India Entry Requirements</h3><p>Completion of the All India Senior School Certificate with an overall average of 60%</p>'
  + '<h3>Nepal Entry Requirements</h3><p>Higher Secondary Education Certificate with a grade average of 65%</p><p>Please contact us for other qualifications</p>'
  + '<h3>Atlantis Entry Requirements</h3><p>Pass</p><h2>Postgraduate entry requirements</h2><h3>India Entry Requirements</h3><p>Bachelor degree with 55%</p>';
const r = aerTableMapRead(html, "https://x", { shape: "heading_panels", sections: [{ heading_contains: "Undergraduate entry requirements", study_level: "Bachelor" }], panel_heading: "Entry Requirements" } as any, refs as any, []);
console.log(JSON.stringify({ rows: r.answer.rows.map((x: any) => [x.country_code, x.study_level, x.min_value, x.quote]), dropped: r.dropped.map((d) => d.reason), onText: r.answer.rows.every((x: any) => r.text.includes(x.quote)) }));`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  const got = JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
  expect(got.rows).toEqual([
    ['IN', 'Bachelor', 60, 'Completion of the All India Senior School Certificate with an overall average of 60%'],
    ['NP', 'Bachelor', 65, 'Higher Secondary Education Certificate with a grade average of 65%'],
  ])
  expect(got.dropped).toEqual(['no_minimum_published', 'unknown_country'])
  expect(got.onText).toBe(true)
})

test('the shape is checked in the reader and in the save function; pre-checked; nothing dropped', () => {
  expect(R).toContain('if (x.shape === "heading_panels") {')
  expect(R).toContain('return "heading_panels needs panel_heading";')
  expect(M).toContain("not like '958cb498%'")
  expect(M).toContain("if v_shape not in ('label_by_level', 'band_ladder', 'heading_panels')")
  const code = M.replace(/\$(pre|p|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})
