// Guards: CF-247 s1968 Engine-AER53 (Platform Admin 16 Dec 2026 12:45 AEDT, direct: "Implement the approved AER corrections using existing architecture and reserved migration 20261217171800"; COORD-S1 #3233; Programme Control #3228, #3229): the v3 resolver keeps a minimum's precedence and carries the course's own applicable rows beside it (Programme Control's 27 scenarios); Website v3 and Zoho v3 serve them; the Admin country and Global panels show whether or not the course has rows; a discipline-group column is served only to a course printing that group; a bare score takes only the unit its column header prints
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'

const MIG = fs.readFileSync('supabase/migrations/20261217171800_cf247_s1968_engine_aer53.sql', 'utf8')
const SQL27 = fs.readFileSync('tests/fixtures/s1968/aer-resolver-27-sql-test.sql', 'utf8')
const run = (name, body) => {
  const dir = fs.mkdtempSync(`/tmp/${name}-`)
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerTableMapRead, aerTableMappingProblem } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
import { entryMatrixParsed } from "${process.cwd()}/supabase/functions/coverage-sweep/entry.ts";
const refs = [{ a2: "IN", a3: "IND", name: "India", official: null }, { a2: "NP", a3: "NPL", name: "Nepal", official: null }];
const parse = (m: any) => entryMatrixParsed(m.answer, m.text, Object.assign([], { forms: [] }) as any, {});
${body}`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  return JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
}

test('A and B, the migration: guarded on the live bodies; v3 composes; Website v3 adds the course rows after a minimum; v1 and every frozen v2 body untouched', () => {
  for (const md5 of ['ee9c170e67136c3f59a8e4ba063ceeff', '4e16996956cea4851c3e85f3db0716d9', '4a795b2c8020ebf05ce7b06d38f0f14c']) expect(MIG).toContain(`<> '${md5}' then raise exception`)
  expect(MIG).toContain("if r->>'step' = '1' then return r; end if;")
  expect(MIG).toContain("'composed', true, 'course_rows', jsonb_array_length(v_ctx)")
  expect(MIG).toContain("z || jsonb_build_object('context', true)")
  expect(MIG).toContain("and coalesce(x.description, '') !~* v_empty")
  expect(MIG).toContain("coalesce(m.audience, 'international') in ('international', 'all')")
  expect(MIG).toContain("if v_res is distinct from (v #> '{item,entry,resolution}') and not (v #>> '{item,entry,resolution,step}' = '5' and v_res->>'step' = '5') then")  // QA #3262: Website v3 serves v3
  expect(MIG).toContain("and coalesce(m.audience, 'international') in ('international', 'all')  -- s1968: audience before precedence")  // QA #3262
  expect(MIG).not.toMatch(/create or replace function security\.entry_resolve_v1\b/)
  expect(MIG).not.toMatch(/create or replace function public\.(website|zoho)_v2_|website_edge_|zoho_edge_|\bapi\./)  // G3
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(MIG).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema)\b|\bdelete\s+from\b|cron\.schedule/i)
  expect(MIG).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|\b(CBSE|NEB|ISC|India|Nepal|Wollongong)\b/)  // Rule 0: no catalogue value
})

test("A, Programme Control's 27 scenarios run against the real resolver in one rolled-back transaction", () => {
  expect(SQL27).toMatch(/^begin;$/m)
  expect(SQL27).toMatch(/^rollback;$/m)
  expect(SQL27).toContain('set local session_replication_role = replica;')
  expect((SQL27.match(/^ \(\s?\d{1,2}, '/gm) || []).length).toBe(29)  // the 27 scenarios and QA #3262's two
  expect(SQL27).toContain("w := public.website_v3_course(c.course_stable_key, r.cc) #> '{item,entry,resolution}';")
  expect(SQL27).toContain('res := security.entry_resolve_v3(c.id, r.cc);')
  for (const want of ["'CBSE 60 percent + Maths required'", "'Maths required + NEB 2.6 GPA4'", "'CBSE 60 percent + Degree required'", "'CBSE 60 percent + Course threshold'"]) expect(SQL27).toContain(want)
  expect(SQL27).toContain("(19, 'No prerequisite is not a requirement', 'IN', '[]', '[{\"kind\":\"subject_prerequisite\",\"text\":\"None\"}]', 'No rows')")
})

test('C, Admin: the country and Global panels mount whether or not the course has its own rows; Global countries join the list; the hidden rows are counted', () => {
  const c = fs.readFileSync('src/CorrelatedBlade.jsx', 'utf8')
  expect(c).toContain('{uwA.done&&!uwA.err&&<UniversityEntryForCountry providerId={providerId} courseId={courseId} hasTable={Number(uwA.data?.total||0)>0} courseRows={entry.some(r=>STUDENT_FACING_ENTRY.has(String(r.status)))}/>}')
  expect(c).not.toContain('!entry.some(r=>STUDENT_FACING_ENTRY.has(String(r.status)))&&<UniversityEntryForCountry')
  expect(c).toContain("[providerId,courseId],!!providerId&&opts.done)")
  expect(c).toContain('countries=orderAerCountries([...own,...(gq.data?.countries||[]).filter(c=>!ownCodes.has(c.code))])')
  expect(c).toContain('data-cb-entry-country-with-course')
  expect(c).toContain('data-cb-entry-country-more=')
  expect(c).toContain('data-cb-entry-more=')
  expect(fs.readFileSync('src/AerWorkspace.jsx', 'utf8')).toContain("data-aer-row-context={x.context?'course':undefined}")
  expect(fs.readFileSync('src/EntryRequirements.jsx', 'utf8')).toContain("data-entry-row-context={r.context?'course':undefined}")
})

test('D, a discipline-group column: each group is its own band (served only to a course printing it); a "-" cell gives no row, never zero', () => {
  const got = run('s1968d', `const html = "<table><tr><th>Country</th><th>Group 1</th><th>Group 2</th><th>Group 3</th></tr><tr><td>India</td><td>77%</td><td>84%</td><td>88%</td></tr><tr><td>Nepal</td><td>3.0</td><td>3.4</td><td>-</td></tr></table>";
const mp = { shape: "label_by_level", label_column: 0, levels: [1, 2, 3].map((g) => ({ header_contains: "Group " + g, study_level: "Bachelor", band: "Group " + g })) };
const m = aerTableMapRead(html, "https://x.edu.au/entry", mp as any, refs as any, []);
const before = aerTableMapRead(html, "https://x.edu.au/entry", { ...mp, levels: mp.levels.map((l: any) => ({ header_contains: l.header_contains, study_level: l.study_level })) } as any, refs as any, []);
console.log(JSON.stringify({ rows: m.answer.rows.map((r: any) => [r.country_code, r.benchmark_band, r.min_value, r.conditions.discipline_group]),
  before: before.answer.rows.map((r: any) => [r.country_code, r.benchmark_band]), bad: aerTableMappingProblem({ ...mp, levels: [{ header_contains: "Group 1", study_level: "Bachelor", band: "" }] }) }));`)
  expect(got.rows.filter((r) => r[0] === 'IN')).toEqual([['IN', 'Group 1', 77, 'Group 1'], ['IN', 'Group 2', 84, 'Group 2'], ['IN', 'Group 3', 88, 'Group 3']])
  expect(got.rows.filter((r) => r[0] === 'NP').map((r) => r[1])).toEqual(['Group 1', 'Group 2'])  // the "-" cell: no row
  expect(got.before.every((r) => r[1] === null)).toBe(true)  // before: every group collapsed onto one level
  expect(got.bad).toBe("a level's band is 1 to 40 characters")
})

test("E, a bare score takes the unit its column header prints, only when the header prints the mapping's words; never invented", () => {
  const got = run('s1968e', `const html = "<table><tr><th>Country</th><th>Bachelor (GPA out of 4)</th><th>Master</th></tr><tr><td>Nepal</td><td>3.4</td><td>3.0</td></tr></table>";
const mp = { shape: "label_by_level", label_column: 0, levels: [{ header_contains: "Bachelor", study_level: "Bachelor", value_scale: "gpa", scale_words: "GPA" }, { header_contains: "Master", study_level: "Master", value_scale: "gpa", scale_words: "GPA" }] };
const m = aerTableMapRead(html, "https://x.edu.au/entry", mp as any, refs as any, []);
console.log(JSON.stringify({ rows: m.answer.rows.map((r: any) => [r.study_level, r.min_value, r.grade_scale, r.conditions.scale_from || null]),
  bad: aerTableMappingProblem({ ...mp, levels: [{ header_contains: "Bachelor", study_level: "Bachelor", value_scale: "gpa" }] }) }));`)
  expect(got.rows).toEqual([['Bachelor', 3.4, 'gpa', 'column_header'], ['Master', null, 'none', null]])  // Master's header prints no "GPA": no unit
  expect(got.bad).toBe("a level's value_scale needs scale_words (2 to 40 characters printed in its header)")
  expect(MIG).toContain("raise exception 'INVALID_INPUT: a label_by_level level''s band is 1 to 40 characters; its value_scale needs scale_words (2 to 40 characters printed in its header)'")
})

test('N1 (QA #3262), a group column is matched whole: "Group 1" is never read from "Group 10", in either header order, and the gate refuses a band its quote or column does not print', () => {
  const got = run('s1968n1', `const html = "<table><tr><th>Country</th><th>Group 10</th><th>Group 1</th></tr><tr><td>India</td><td>90%</td><td>60%</td></tr></table>";
const mp = { shape: "label_by_level", label_column: 0, levels: [1, 10].map((g) => ({ header_contains: "Group " + g, study_level: "Bachelor", band: "Group " + g })) };
const m = aerTableMapRead(html, "https://x.edu.au/entry", mp as any, refs as any, []);
const wrong = { rows: [{ country_code: "IN", country_name: "India", study_level: "Bachelor", qualification_name: "", min_grade: "90%", min_value: 90, grade_scale: "percentage",
  benchmark_band: "Group 1", course_name: null, confidence: 0.9, conditions: { column: "Group 10", discipline_group: "Group 1" }, quote: "Country: India | Group 10: 90%" }] };
const g = entryMatrixParsed(wrong, "Country: India | Group 10: 90%", Object.assign([], { forms: [] }) as any, {});
const g2 = entryMatrixParsed({ rows: [{ ...wrong.rows[0], quote: "Country: India | Group 10: 90% | Group 1: 60%" }] }, "Country: India | Group 10: 90% | Group 1: 60%", Object.assign([], { forms: [] }) as any, {});
console.log(JSON.stringify({ rows: m.answer.rows.map((r: any) => [r.benchmark_band, r.min_value, r.conditions.column]),
  gate: g.dropped.map((d: any) => d.reason), gate2: g2.dropped.map((d: any) => d.reason) }));`)
  expect(got.rows).toEqual([['Group 1', 60, 'Group 1'], ['Group 10', 90, 'Group 10']])
  expect(got.gate).toEqual(['band_not_in_quote'])
  expect(got.gate2).toEqual(['band_not_in_column'])
})

test('N2 to N6 (QA 14:19): a level matching two columns, two levels on one column, a score above its "out of", a header that says more than its minimum, and scale words inside another word never give a value or a unit', () => {
  const got = run('s1968n2', `const T = (h: string[], c: string[]) => "<table><tr>" + h.map((x) => "<th>" + x + "</th>").join("") + "</tr><tr>" + c.map((x) => "<td>" + x + "</td>").join("") + "</tr></table>";
const rd = (html: string, levels: any[]) => { const m = aerTableMapRead(html, "https://x.edu.au/entry", { shape: "label_by_level", label_column: 0, levels } as any, refs as any, []); return { reason: m.reason, rows: m.answer.rows.map((r: any) => [r.study_level, r.min_value, r.grade_scale]) } };
console.log(JSON.stringify({
  n2: rd(T(["Country", "Group 1 CBSE", "Group 1 other boards"], ["India", "75%", "85%"]), [{ header_contains: "Group 1", study_level: "Bachelor", band: "Group 1" }]),
  n3: rd(T(["Country", "Group 1 GPA", "Percentile"], ["India", "3.4", "88"]), [{ header_contains: "Group 1", study_level: "Bachelor" }, { header_contains: "GPA", study_level: "Master" }]),
  n4: rd(T(["Country", "Bachelor (GPA out of 4)"], ["Nepal", "7.5"]), [{ header_contains: "Bachelor", study_level: "Bachelor", value_scale: "gpa", scale_words: "GPA" }]),
  n5: rd(T(["Country", "Bachelor GPA not used; percentage"], ["Nepal", "75"]), [{ header_contains: "Bachelor", study_level: "Bachelor", value_scale: "gpa", scale_words: "GPA" }]),
  n6: rd(T(["Country", "Bachelor (GPA)"], ["Nepal", "3.2"]), [{ header_contains: "Bachelor", study_level: "Bachelor", value_scale: "gpa", scale_words: "PA" }]),
  n7: rd(T(["Country", "Bachelor average GPA of admitted cohort"], ["Nepal", "3.4"]), [{ header_contains: "Bachelor", study_level: "Bachelor", value_scale: "gpa", scale_words: "GPA" }]) }));`)
  expect(got.n2).toEqual({ reason: 'a mapped level matches more than one column', rows: [] })
  expect(got.n3).toEqual({ reason: 'two mapped levels read the same column', rows: [] })
  for (const k of ['n4', 'n5', 'n6', 'n7']) expect(got[k].rows).toEqual([['Bachelor', null, 'none']])  // printed as is, no unit, no value
})
