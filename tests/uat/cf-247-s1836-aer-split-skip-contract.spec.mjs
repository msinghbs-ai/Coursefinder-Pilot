// Guards: CF-247 s1836 (COORD-20261208-450 item 6; S1-English-Entry 8 Dec 2026 14:13): two opt-in aer-table-map-v1 mapping keys, off by default. split_labelled_sentences splits a cell where a sentence ends and the next opens "Label:" when each part prints its own minimum (CDU India State Boards, Nepal NEB and pre-2018 HSC); skip_text_contains drops a label, cell, piece or panel line holding a listed phrase, named no_minimum_published since s1847 (CSU link label). A mapping without them reads as before. Reader container only; deploys only with COORD's reader-build confirmation
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'  // gold1-fix item 10: the AER minimum patterns are reader rules; the specs read with today's values

const R = fs.readFileSync('supabase/functions/coverage-sweep/aer-table-map.ts', 'utf8')
const run = (name, body) => {
  const dir = fs.mkdtempSync(`/tmp/${name}-`)
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerTableMapRead, aerTableMappingProblem, aerCellPieces, aerTableMapCompleteness } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
import { entryMatrixParsed } from "${process.cwd()}/supabase/functions/coverage-sweep/entry.ts";
const refs = [{ a2: "IN", a3: "IND", name: "India", official: null }, { a2: "NP", a3: "NPL", name: "Nepal", official: null }];
const parse = (m: any) => entryMatrixParsed(m.answer, m.text, Object.assign([], { forms: [] }) as any, { qualifications: [] });
${body}`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  return JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
}
const CDU = `const html = "<table><tr><th>Country</th><th>New CDU recommendation (ATAR 60 Baseline)</th></tr>"
 + "<tr><td>India</td><td>CBSE/CISCE: Minimum 60% average in best 4 academic subjects (including English). OR, Higher Secondary Certificate (State Boards): Punjab &amp; Haryana: Minimum 75% in best 4 academic subjects. Other State Boards: Minimum 65% in best 4 academic subjects. Exclude local languages and non-academic subjects).</td></tr>"
 + "<tr><td>Nepal</td><td>National Examination Board (NEB) Year 12: A minimum GPA of 2.6 (out of 4.0) in the best 4 academic subjects. Nepalese Higher Secondary Certificate (Pre-2018 system): A minimum grade average of 65% in the best 4 academic subjects (across Year 11 and 12).</td></tr></table>";
const map = (extra: any) => ({ shape: "label_by_level", table: { header_contains: ["country", "cdu recommendation"] }, levels: [{ study_level: "Undergraduate", header_contains: "CDU recommendation" }], audience: "international", label_column: 0, ...extra });`

test('CDU: with split_labelled_sentences each qualification is its own row named by its label (s1847), quoted as printed, and passes the page check', () => {
  const got = run('s1836a', `${CDU}
const m = aerTableMapRead(html, "https://www.cdu.edu.au/international/how-apply/entry-requirements", map({ split_labelled_sentences: true }) as any, refs as any, []);
const p = parse(m);
console.log(JSON.stringify({ rows: p.rows.map((r: any) => [r.country_code, r.min_value, r.qualification_name]), held: (p.dropped || []).length }));`)
  expect(got.rows).toEqual([
    ['IN', 60, 'CBSE/CISCE'],
    ['IN', 75, 'Higher Secondary Certificate (State Boards): Punjab & Haryana'],
    ['IN', 65, 'Other State Boards'],
    ['NP', 2.6, 'National Examination Board (NEB) Year 12'],
    ['NP', 65, 'Nepalese Higher Secondary Certificate (Pre-2018 system)'],
  ])
})

test('without the key the same table reads exactly as before (joined pieces stay joined)', () => {
  const got = run('s1836b', `${CDU}
const m = aerTableMapRead(html, "https://www.cdu.edu.au/x", map({}) as any, refs as any, []);
console.log(JSON.stringify(m.answer.rows.map((r: any) => [r.country_code, r.min_value])));`)
  expect(got).toEqual([['IN', 60], ['IN', 75], ['NP', 2.6]])
})

test('a sentence with no minimum stays with the part before it; a label with no minimum never starts a row', () => {
  const got = run('s1836c', `console.log(JSON.stringify([
  aerCellPieces("Board A: Minimum 70% overall. Note: subjects are listed on the page. Board B: Minimum 60% overall.", true),
  aerCellPieces("Board A: Minimum 70% overall. Note: see the table.", true),
  aerCellPieces("Board A: Minimum 70% overall. Board B: Minimum 60% overall.", false)]));`)
  expect(got[0]).toEqual(['Board A: Minimum 70% overall. Note: subjects are listed on the page.', 'Board B: Minimum 60% overall.'])
  expect(got[1]).toEqual(['Board A: Minimum 70% overall. Note: see the table.'])
  expect(got[2]).toEqual(['Board A: Minimum 70% overall. Board B: Minimum 60% overall.'])
})

test('CSU: skip_text_contains drops the link label as no_minimum_published (s1847: nothing lost for the completeness check); the real rows stay', () => {
  const got = run('s1836d', `const html = "<h2>Undergraduate entry requirements</h2><h3>India Entry Requirements</h3><p>Overall score of 60% in 4 Academic subjects: CBSE</p><p>View comprehensive entry requirements table</p>";
const base = { shape: "heading_panels", panel_heading: "Entry Requirements", sections: [{ heading_contains: "Undergraduate entry requirements", study_level: "Undergraduate" }], audience: "international" };
const a = aerTableMapRead(html, "https://study.csu.edu.au/international/entry", { ...base, skip_text_contains: ["View comprehensive entry requirements"] } as any, refs as any, []);
const b = aerTableMapRead(html, "https://study.csu.edu.au/international/entry", base as any, refs as any, []);
console.log(JSON.stringify({ a: a.answer.rows.map((r: any) => r.min_value), ad: a.dropped.map((d: any) => d.reason), complete: aerTableMapCompleteness(a).status, b: b.answer.rows.length,
  bad: [aerTableMappingProblem({ ...base, skip_text_contains: ["ab"] }), aerTableMappingProblem({ ...base, split_labelled_sentences: "yes" }), aerTableMappingProblem({ ...base, skip_text_contains: ["View comprehensive"] })] }));`)
  expect(got.a).toEqual([60])
  expect(got.ad).toEqual(['no_minimum_published'])
  expect(got.complete).toBe('complete')
  expect(got.b).toBe(2)
  expect(got.bad[0]).toContain('skip_text_contains')
  expect(got.bad[1]).toContain('split_labelled_sentences')
  expect(got.bad[2]).toBeNull()
})

test('the reader stays pure and the keys are opt-in', () => {
  expect(R).toContain('split_labelled_sentences?: boolean;')
  expect(R).toContain('skip_text_contains?: string[];')
  expect(R).toContain('aerCellPieces(cell, m.split_labelled_sentences === true)')
  expect(R).toContain('aerCellPieces(c.v, m.split_labelled_sentences === true)')
  expect(R).not.toMatch(/fetch\(|openrouter|firecrawl/i)
})
