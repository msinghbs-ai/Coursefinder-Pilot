// Guards: CF-247 s1775 (COORD-20261207-399, PDF_TABLE): the AER v2 mapping reader reads a ruled PDF entry table (pdf_rows) from pdf.ts's proven text: the country from a section bar or a named column, the level from a level column (VU) or one column per level (Federation), each row quoted as a proven line, a bare result taking its scale from the column before it; unmapped levels and contact cells are named drops; the container reads a PDF only with a pdf_rows mapping; the submit function sends a stored PDF only when its mapping is pdf_rows
// CF-247 s1775. supabase/migrations/20261213231100_cf247_s1775_aer_pdf_rows.sql, supabase/functions/coverage-sweep/aer-table-map.ts, cloudflare/reader-burst/container/server.ts
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'  // gold1-fix item 10: the AER minimum patterns are reader rules; the specs read with today's values

const M = fs.readFileSync('supabase/migrations/20261213231100_cf247_s1775_aer_pdf_rows.sql', 'utf8')
const SV = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')

test('VU and Federation shaped tables give one quoted row per mapped level', () => {
  const dir = fs.mkdtempSync('/tmp/s1775-')
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerPdfRowsRead } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
const refs = [["IN","IND","India"],["NP","NPL","Nepal"],["AL","ALB","Albania"]].map(([a2,a3,name]) => ({ a2, a3, name, official: null }));
const vu = ["| Highest qualification | VU course | Level of completion | Result |", "| --- | --- | --- | --- |", "§ NEPAL",
  "| NEPAL | Highest qualification: Higher Secondary Certificate | VU course: Bachelor courses | Level of completion: Completed with an overall average of | Result: 65% |",
  "| NEPAL | Highest qualification: School Leaving Certificate Examination (Grade XII) | VU course: Diploma | Level of completion: Completed with a GPA of | Result: 2.41 (out of 4) |",
  "| NEPAL | Highest qualification: Masters degree | VU course: Doctor of Philosophy | Level of completion: Completed | Result: Pass |"].join("\\n");
const a = aerPdfRowsRead(vu, [], { shape: "pdf_rows", country: { from: "section" }, level_header: "VU course", qualification_header: "Highest qualification", minimum_header: "Result",
  levels: [{ header_contains: "Bachelor", study_level: "Bachelor" }, { header_contains: "Diploma", study_level: "Diploma" }] } as any, refs as any, []);
const fed = ["| COUNTRY | Undergraduate Entry | Higher Education Diploma Entry |", "| --- | --- | --- |",
  "| COUNTRY: India | Undergraduate Entry: Senior School Certificate with a minimum of 60% | Higher Education Diploma Entry: Senior School Certificate with a minimum of 50% |",
  "| COUNTRY: Albania | Undergraduate Entry: Case-by-case basis |"].join("\\n");
const b = aerPdfRowsRead(fed, ["| COUNTRY: India | Higher Education Diploma Entry: Senior School Certificate with a minimum of 50% |"], { shape: "pdf_rows", country: { from: "column", header: "COUNTRY" },
  levels: [{ header_contains: "Undergraduate Entry", study_level: "Bachelor" }, { header_contains: "Higher Education Diploma", study_level: "Diploma" }] } as any, refs as any, []);
const f = (r: any) => ({ rows: r.answer.rows.map((x: any) => [x.country_code, x.study_level, x.min_grade, x.min_value, x.grade_scale]), dropped: r.dropped.map((d: any) => d.reason), onText: r.answer.rows.every((x: any) => r.text.includes(x.quote)) });
console.log(JSON.stringify({ vu: f(a), fed: f(b), fedQuote: b.answer.rows[1]?.quote }));`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  const got = JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
  expect(got.vu.rows).toEqual([['NP', 'Bachelor', '65%', 65, 'percentage'], ['NP', 'Diploma', '2.41 (out of 4)', 2.41, 'gpa']])
  expect(got.vu.dropped).toEqual(['level_not_mapped'])
  expect(got.fed.rows).toEqual([['IN', 'Bachelor', 'minimum of 60%', 60, 'percentage'], ['IN', 'Diploma', 'minimum of 50%', 50, 'percentage']].map((r) => [r[0], r[1], expect.stringContaining(String(r[3]) + '%'), r[3], r[4]]))
  expect(got.fed.dropped).toEqual(['no_minimum_published'])
  expect(got.fedQuote).toBe('| COUNTRY: India | Higher Education Diploma Entry: Senior School Certificate with a minimum of 50% |')
  expect(got.vu.onText && got.fed.onText).toBe(true)
})

test('the container reads a PDF only with a pdf_rows mapping, or with the aligned grid reader switched on (s2241); the submit sends a PDF only then; pre-checked; nothing dropped', () => {
  // s2241: the job's own switch (off unless it is exactly true) is the one other way in; without either, a PDF is refused as before
  expect(SV).toContain('const gridOn = j.grid?.on === true;')
  expect(SV).toContain('if (isPdf && j.mapping?.shape !== "pdf_rows" && !gridOn) return out(415, { ok: false, error: "NOT_HTML", request_id: rid });')
  expect(SV).toContain('const m = aerPdfRowsRead(t.text, t.forms, j.mapping, refs, quals, aliases0);')
  expect(SV).toContain('let { pages, t } = pdfTablesScoped(await pdfPages(doc, OPS, maxPages));')
  expect(M).toContain("not like '533cefec%'")
  expect(M).toContain("not like '3bef57bd%'")
  expect(M).toContain("order by (m0.source_id = s.id) desc nulls last, m0.version desc limit 1) = 'pdf_rows');")
  const code = M.replace(/\$(pre|p|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})
