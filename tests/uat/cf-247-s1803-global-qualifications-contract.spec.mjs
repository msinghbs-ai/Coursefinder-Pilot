// Guards: CF-247 s1803 (COORD-20261207-412, -414, part three; Platform Admin 7 Dec 2026 21:52 and 21:53): global qualifications are read beside the country rows (a mapped qualification column, or with international_in_country a qualification printed under a country) and keep the countries they apply to as printed; the AER decision adapter decides the qualification rows with the row rules and a scale rule per qualification (scales as data); a university's own "no minimum published" statement is recorded by rules and counts as covered; nothing is added to the consumer API
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'  // gold1-fix item 10: the AER minimum patterns are reader rules; the specs read with today's values

const M = fs.readFileSync('supabase/migrations/20261213243000_cf247_s1803_global_qualifications.sql', 'utf8')
const run = (name, body) => {
  const dir = fs.mkdtempSync(`/tmp/${name}-`)
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerTableMapRead, aerPdfRowsRead, aerTableMappingProblem } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
import { entryMatrixParsed } from "${process.cwd()}/supabase/functions/coverage-sweep/entry.ts";
const quals = [{ code: "IB_DP", aliases: ["ib diploma", "international baccalaureate diploma", "ib"] }, { code: "GCE_A", aliases: ["gce a levels", "a levels"] }];
const refs = [{ a2: "IN", a3: "IND", name: "India", official: null }, { a2: "NP", a3: "NPL", name: "Nepal", official: null }];
const parse = (m: any) => entryMatrixParsed(m.answer, m.text, Object.assign([], { forms: [] }) as any, { qualifications: quals });
${body}`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  return JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
}

test('a mapped qualification column reads that qualification for the row\'s country, as printed', () => {
  const got = run('s1803a', `const html = "<table><tr><th>Country</th><th>Bachelor</th><th>IB Diploma</th></tr><tr><td>India</td><td>CBSE 70%</td><td>Minimum 28 points</td></tr></table>";
const m = aerTableMapRead(html, "https://x.edu.au/entry", { shape: "label_by_level", label_column: 0, levels: [{ header_contains: "Bachelor", study_level: "Bachelor" }, { header_contains: "IB Diploma", study_level: "Bachelor", qualification_code: "IB_DP" }] } as any, refs as any, quals);
const p = parse(m);
console.log(JSON.stringify({ rows: p.rows.map((r: any) => [r.country_code, r.min_value]), q: p.qualification_rows.map((x: any) => [x.qualification_code, x.min_value, x.applicability, x.applicable_countries]) }));`)
  expect(got.rows).toEqual([['IN', 70]])
  expect(got.q).toEqual([['IB_DP', 28, 'countries', ['IN']]])
})

test('with international_in_country, IB printed in the India panel is IB\'s row for India; without it the line stays an India row', () => {
  const body = (flag) => `const html = "<h2>Undergraduate entry requirements</h2><h3>India Entry Requirements</h3><p>CBSE with 65% average</p><p>IB Diploma with 26 points</p>";
const m = aerTableMapRead(html, "https://x.edu.au/entry", { shape: "heading_panels", panel_heading: "Entry Requirements", sections: [{ heading_contains: "Undergraduate entry", study_level: "Bachelor" }]${flag} } as any, refs as any, quals);
const p = parse(m);
console.log(JSON.stringify({ rows: p.rows.map((r: any) => [r.country_code, r.min_value]), q: p.qualification_rows.map((x: any) => [x.qualification_code, x.min_value, x.applicability, x.applicable_countries]) }));`
  const on = run('s1803b', body(', international_in_country: true'))
  expect(on.rows).toEqual([['IN', 65]])
  expect(on.q).toEqual([['IB_DP', 26, 'countries', ['IN']]])
  const off = run('s1803c', body(''))
  expect(off.q).toEqual([])
  expect(off.rows.length).toBe(2)
})

test('a pdf_rows qualification column and the mapping checks', () => {
  const got = run('s1803d', `const t = ["| COUNTRY | Undergraduate Entry | IB |", "| --- | --- | --- |", "| COUNTRY: Nepal | Undergraduate Entry: NEB with GPA 2.8 | IB: IB Diploma with 27 points |"].join("\\n");
const m = aerPdfRowsRead(t, [], { shape: "pdf_rows", country: { from: "column", header: "COUNTRY" }, levels: [{ header_contains: "Undergraduate Entry", study_level: "Bachelor" }, { header_contains: "IB", study_level: "Bachelor", qualification_code: "IB_DP" }] } as any, refs as any, quals);
const p = parse(m);
console.log(JSON.stringify({ q: p.qualification_rows.map((x: any) => [x.qualification_code, x.min_value, x.applicable_countries]), bad: aerTableMappingProblem({ shape: "label_by_level", levels: [{ header_contains: "x", study_level: "y", qualification_code: "ib dp" }] }), flag: aerTableMappingProblem({ shape: "label_by_level", levels: [{ header_contains: "x", study_level: "y" }], international_in_country: "yes" }) }));`)
  expect(got.q).toEqual([['IB_DP', 27, ['NP']]])
  expect(got.bad).toContain('qualification_code')
  expect(got.flag).toContain('international_in_country')
})

test('the database: countries recorded as printed, qualification rows decided by rules and scales, the statement by rules, nothing added to the consumer API', () => {
  for (const s of ["when v_qx->>'applicability' = 'countries' and jsonb_typeof(v_qx->'applicable_countries') = 'array'", "applicable_countries, level_label,",
    "select q.id from catalogue.provider_qualification_requirements q where r.id is not null and q.run_id = r.id and q.status = 'proposed') z),",
    "and coalesce(p.applicable_countries, '{}'::text[]) = coalesce(a.applicable_countries, '{}'::text[]));",
    "create table if not exists pipeline.aer_qualification_scales (", "('IB_DP', 'points', 24, 45, null::text[])", "('GCE_A', 'letter', null, null, array['A*', 'A', 'B', 'C', 'D', 'E'])",
    "then 'no_qualification_scale'", "then 'outside_qualification_scale'", "v_held := v_held || v_qheld;",
    "create table if not exists catalogue.provider_entry_statements (", "v_why := v_why || 'not_own_page'::text;", "v_why := v_why || 'quote_not_in_stored_text'::text;",
    "or exists (select 1 from catalogue.provider_entry_statements st where st.provider_id = e.provider_id and st.status = 'active')) act,"]) expect(M).toContain(s)
  expect(M).toMatch(/comment on table pipeline\.aer_qualification_scales is/)
  expect(M).toMatch(/comment on table catalogue\.provider_entry_statements is/)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\s/im)
  expect(M).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(fs.readFileSync('tests/fixtures/s1803/s1803-tests.sql', 'utf8')).toContain("'an item of qualification rows only is decided by the same rules'")
})
