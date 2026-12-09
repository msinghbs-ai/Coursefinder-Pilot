// Guards: CF-247 s1847 (S2-Build, CDU and CSU re-reads on build ab1854077cc9, COORD 8 Dec 2026 16:46 and 16:59): under split_labelled_sentences a piece printed "Label: Minimum ..." is named by its label (so the AER decision adapter's one-qualification rule admits it); a line skipped by skip_text_contains is no_minimum_published and still a line of its panel (so a panel holding only a link to another table is not a lost row for the completeness check or D-R3); mappings without the s1836 keys read as before
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'  // gold1-fix item 10: the AER minimum patterns are reader rules; the specs read with today's values

const R = fs.readFileSync('supabase/functions/coverage-sweep/aer-table-map.ts', 'utf8')
const run = (name, body) => {
  const dir = fs.mkdtempSync(`/tmp/${name}-`)
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerTableMapRead, aerTableMapCompleteness } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
const refs = [{ a2: "IN", a3: "IND", name: "India", official: null }, { a2: "HK", a3: "HKG", name: "Hong Kong", official: null }];
${body}`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  return JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
}

test('a panel holding only the skipped link line is complete, not panel_without_lines', () => {
  const got = run('s1847a', `const html = "<h2>Undergraduate entry requirements</h2><h3>India Entry Requirements</h3><p>Overall score of 60% in 4 Academic subjects: CBSE</p><h3>Hong Kong Entry Requirements</h3><p>View comprehensive entry requirements table</p>";
const r = aerTableMapRead(html, "https://study.csu.edu.au/x", { shape: "heading_panels", panel_heading: "Entry Requirements", sections: [{ heading_contains: "Undergraduate entry requirements", study_level: "Undergraduate" }], skip_text_contains: ["View comprehensive entry requirements"] } as any, refs as any, []);
console.log(JSON.stringify({ rows: r.answer.rows.length, dropped: r.dropped.map((d: any) => [d.reason, d.country, d.skip]), complete: aerTableMapCompleteness(r).status }));`)
  expect(got.rows).toBe(1)
  expect(got.dropped).toEqual([['no_minimum_published', 'Hong Kong', 'skip_text_contains']])
  expect(got.complete).toBe('complete')
})

test('the label name applies only under split_labelled_sentences', () => {
  const got = run('s1847b', `const html = "<table><tr><th>Country</th><th>Bachelor</th></tr><tr><td>India</td><td>Other State Boards: Minimum 65% in best 4 academic subjects.</td></tr></table>";
const m = { shape: "label_by_level", label_column: 0, levels: [{ header_contains: "Bachelor", study_level: "Undergraduate" }] };
const a = aerTableMapRead(html, "https://x.edu.au/e", { ...m, split_labelled_sentences: true } as any, refs as any, []);
const b = aerTableMapRead(html, "https://x.edu.au/e", m as any, refs as any, []);
console.log(JSON.stringify([a.answer.rows[0].qualification_name, b.answer.rows[0].qualification_name]));`)
  expect(got[0]).toBe('Other State Boards')
  expect(got[1]).toBe('Other State Boards: Minimum 65% in best 4 academic subjects')
})

test('the source carries the s1847 rules', () => {
  expect(R).toContain('const skipped = (country: string, quote: string) => ({ reason: "no_minimum_published", country, quote: String(quote).slice(0, 300), skip: "skip_text_contains" });')
  expect(R).toContain('const x = m.split_labelled_sentences === true ? LABEL_MIN.exec(piece) : null;')
  expect(R).not.toContain('reason: "label_not_qualification"')
})
