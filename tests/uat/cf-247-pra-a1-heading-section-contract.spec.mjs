// Guards: v7.2 PR-A A1 (Platform Admin, approved by name 9 Dec 2026 15:05 and 17:45 AEDT; ADMITTANCE-FLOW G2, PLATFORM-WIDE-ITEMS P1): the AER v2 heading_section layout reads a course page's own entry sentence block (headings, stops, connectors, kind and skip phrases all from the university's reader rule aer.heading_sections, none in code); each requirement line is a verbatim quote proposed to Layer 4 (decider person; the machine rule refuses it); only active prior_qualification or minimum_grade rows count as the course having entry rows; the run is a catalogued dispatcher target reading stored copies only
// v7.2 PR-A A1. supabase/functions/coverage-sweep/aer-table-map.ts (aerHeadingSectionRead), supabase/functions/coverage-sweep/index.ts (mode aer_section_read),
// supabase/migrations/20261214010000_cf247_pra_a1_entry_heading_sections.sql. Fixtures: tests/fixtures/aer-heading-section/*.txt, each a byte-for-byte
// excerpt of the stored page_text_v1 text of the named evidence (md5 of the excerpt checked against the live text on 9 Dec 2026):
//   federation-085622M-47d44605.txt  evidence 47d44605-21f6-47c7-8709-b8a6051dbee4, page text md5 d29b9f27bfd7a2d8f4357251ddcdae0a, excerpt md5 489b5e252f379ab4ae55a98955b02cd8
//   vu-0101340-ed8de0c1.txt          evidence ed8de0c1-2c61-456e-a6c3-bad010e015f9, page text md5 50ad4fb51457addee566524e95ed6791, excerpt md5 74ce153608bec0861535ba451ab73c93
//   vu-116634B-fea9ad53.txt          evidence fea9ad53-91ae-47b2-b065-d9dd6b4ccbd4, page text md5 6a9b1efe29865131a151c1bf3de8565e, excerpt md5 f03f0eec1019a22a9be15c68c7a41bf9
//   csu-120702E-ea1aec98.txt         evidence ea1aec98-871d-4e94-a18d-f32f76fb49e8, page text md5 32945c0f5cc462ea96186d028d0dbf7a, excerpt md5 56a75037fd97f2d28d94258d13fca176
// The headings and phrases below are the test's mapping fixtures (what COORD sets as rule rows), never reader code.
import fs from 'node:fs'
import crypto from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'
import '../fixtures/aer-minimum-rules.mjs'  // gold1-fix item 10: the AER minimum patterns are reader rules; the specs read with today's values

const FX = 'tests/fixtures/aer-heading-section'
const MD5 = {
  'federation-085622M-47d44605.txt': '489b5e252f379ab4ae55a98955b02cd8',
  'vu-0101340-ed8de0c1.txt': '74ce153608bec0861535ba451ab73c93',
  'vu-116634B-fea9ad53.txt': 'f03f0eec1019a22a9be15c68c7a41bf9',
  'csu-120702E-ea1aec98.txt': '56a75037fd97f2d28d94258d13fca176',
}
const M = fs.readFileSync('supabase/migrations/20261214010000_cf247_pra_a1_entry_heading_sections.sql', 'utf8')
const READER = fs.readFileSync('supabase/functions/coverage-sweep/aer-table-map.ts', 'utf8')
const IDX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')

// the university rule values (reader rule aer.heading_sections, "role=phrase"), as COORD sets them with security.reader_rule_set_v1
const PAIRS = {
  'federation-085622M-47d44605.txt': ['start=Admission criteria', 'start_prefix=Admission criteria for applicants with', 'stop=English language requirements', 'stop=How to apply',
    'kind:work_experience=experience', 'kind:prior_qualification=bachelor degree', 'kind:prior_qualification=VET qualification', 'skip=IELTS', 'audience=all'],
  'vu-0101340-ed8de0c1.txt': ['start=Entry requirements', 'stop=Credit for skills', 'stop=English language requirements', 'stop=How to apply',
    'kind:prior_qualification=bachelor degree', 'kind:work_experience=experience', 'skip=does not guarantee', 'skip=IELTS', 'skip=TOEFL', 'skip=PTE:', 'skip=ISPLR', 'audience=all'],
  'vu-116634B-fea9ad53.txt': ['start=Admission criteria', 'stop=Special entry programs', 'stop=English language requirements', 'or=OR', 'and=PLUS',
    'kind:work_experience=work experience', 'kind:prior_qualification=bachelor degree', 'kind:prior_qualification=graduate certificate', 'skip=IELTS', 'audience=all'],
  'csu-120702E-ea1aec98.txt': ['start=Academic entry requirements', 'stop=Language requirements', 'stop=English language requirements', 'or=OR',
    'kind:prior_qualification=bachelor degree', 'skip=No credit will be granted', 'audience=all'],
}
// the same reading of the pairs as security.aer_heading_section_mapping_v1 (checked live, read-only, for the VU 116634B value on 9 Dec 2026)
function mappingOf(pairs) {
  const x = pairs.map((e, o) => ({ o, r: e.slice(0, e.indexOf('=')).trim().toLowerCase(), v: e.slice(e.indexOf('=') + 1).trim() }))
  const all = (r) => { const a = x.filter((y) => y.r === r).map((y) => y.v); return a.length ? a : undefined }
  const kinds = []
  for (const y of x.filter((z) => z.r.startsWith('kind:'))) { const k = y.r.slice(5), f = kinds.find((q) => q.kind === k); if (f) f.contains.push(y.v); else kinds.push({ kind: k, contains: [y.v] }) }
  const m = { shape: 'heading_section', audience: all('audience')?.[0], skip_text_contains: all('skip'),
    section: { start: all('start'), start_prefix: all('start_prefix'), stop: all('stop'), kinds, connectors: { or: all('or'), and: all('and') } } }
  return JSON.parse(JSON.stringify(m))
}
const MAPS = Object.fromEntries(Object.entries(PAIRS).map(([f, p]) => [f, mappingOf(p)]))

function runReader() {
  const dir = fs.mkdtempSync('/tmp/pra-a1-')
  fs.writeFileSync(`${dir}/maps.json`, JSON.stringify(MAPS))
  fs.writeFileSync(`${dir}/t.ts`, `import "${process.cwd()}/tests/fixtures/aer-minimum-rules.mjs";
import { aerHeadingSectionRead, aerTableMappingProblem } from "${process.cwd()}/supabase/functions/coverage-sweep/aer-table-map.ts";
import fs from "node:fs";
const maps = JSON.parse(fs.readFileSync("${dir}/maps.json", "utf8"));
const out: any = {};
for (const [f, m] of Object.entries(maps)) {
  const text = fs.readFileSync("${process.cwd()}/${FX}/" + f, "utf8");
  const r = aerHeadingSectionRead(text, m as any);
  out[f] = { problem: aerTableMappingProblem(m), rows: r.answer.rows.map((x: any) => ({ kind: x.kind, quote: x.quote, pathway: x.pathway, joined_by: x.joined_by })),
             dropped: r.dropped.map((d: any) => d.reason + ": " + d.quote.slice(0, 50)), onPage: r.answer.rows.every((x: any) => text.includes(x.quote)), reason: r.reason };
}
const bad = (m: any) => aerHeadingSectionRead("Admission criteria\\nA bachelor degree", m).reason;
out.refused = [bad({ shape: "heading_section" }), bad({ shape: "heading_section", section: { start: ["Admission criteria"], stop: ["How to apply"], kinds: [{ kind: "made_up", contains: ["x y"] }] } }),
               bad({ shape: "heading_section", section: { start: [], stop: ["x y"], kinds: [{ kind: "general_note", contains: ["x y"] }] } })];
console.log(JSON.stringify(out));`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  return JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
}

test('the fixtures are the stored page text, byte for byte', () => {
  for (const [f, want] of Object.entries(MD5)) expect(crypto.createHash('md5').update(fs.readFileSync(`${FX}/${f}`)).digest('hex'), f).toBe(want)
})

test('each stored page with its university mapping gives the expected rows, quoted verbatim; lead-ins and English lines are dropped', () => {
  const got = runReader()
  for (const f of Object.keys(MAPS)) { expect(got[f].problem, f).toBeNull(); expect(got[f].onPage, f).toBe(true) }
  const fed = got['federation-085622M-47d44605.txt']
  expect(fed.rows).toEqual([
    { kind: 'prior_qualification', quote: 'Successful completion of a Bachelor degree in engineering, science, business or information technology.', pathway: 'Admission criteria for applicants with Higher Education study', joined_by: null },
    { kind: 'prior_qualification', quote: 'Successful completion of a relevant VET qualification at Certificate III level or higher.', pathway: 'Admission criteria for applicants with a Vocational Education and Training study', joined_by: null },
    { kind: 'work_experience', quote: '5 years full-time or part-time of industry experience.', pathway: 'Admission criteria for applicants with work and life experience', joined_by: null }])
  // the "Alternative pathways" lines below "How to apply" are outside every block, so their degree and experience words are never read
  expect(fed.dropped).toEqual([])
  const vu1 = got['vu-0101340-ed8de0c1.txt']
  expect(vu1.rows.map((r) => [r.kind, r.quote])).toEqual([['prior_qualification', 'Completion of an Australian Bachelor degree (or equivalent).']])
  expect(vu1.dropped[0]).toMatch(/^skip_text_contains: Meeting the minimum admission requirements/)
  expect(vu1.dropped.filter((d) => d.startsWith('skip_text_contains')).length).toBe(7)
  const vu2 = got['vu-116634B-fea9ad53.txt']
  expect(vu2.rows.map((r) => [r.kind, r.joined_by])).toEqual([['prior_qualification', null], ['prior_qualification', 'or'], ['work_experience', 'or']])
  expect(vu2.rows[0].quote).toBe('Completion of an Australian Bachelor degree (or equivalent) in a similar discipline*')
  expect(vu2.rows[1].quote).toBe('Completion of an Australian Graduate Certificate (or equivalent) in a similar discipline')
  // a line longer than the quote limit is quoted as its opening whole sentence(s)
  expect(vu2.rows[2].quote).toBe('Applicants without an undergraduate qualification may be admitted to the Graduate Certificate based on approved work experience.')
  expect(vu2.dropped.map((d) => d.split(':')[0])).toEqual(['skip_text_contains', 'no_kind_phrase'])
  const csu = got['csu-120702E-ea1aec98.txt']
  expect(csu.rows.map((r) => [r.kind, r.joined_by])).toEqual([['prior_qualification', null], ['prior_qualification', 'or']])
  expect(csu.rows[0].quote).toMatch(/^Applicants must hold a bachelor degree \(AQF7\) that includes/)
  expect(csu.dropped.map((d) => d.split(':')[0])).toEqual(['no_kind_phrase', 'skip_text_contains'])
  expect(got.refused.every((r) => /^mapping refused: /.test(r))).toBe(true)
})

test('the reader holds no heading, kind or skip word of its own', () => {
  const fn = READER.slice(READER.indexOf('export const AER_SECTION_READER'))
  for (const w of ['Admission criteria', 'Entry requirements', 'Academic entry', 'English language', 'bachelor', 'IELTS', 'experience', 'guarantee', 'How to apply', 'PLUS'])
    expect(fn.toLowerCase().includes(w.toLowerCase()), w).toBe(false)
  expect(IDX).toContain('if (mode === "aer_section_read") {')
  expect(IDX).toContain('const text = readPageText(raw, null).text, page = flat(text);')
  expect(IDX).toContain('const r = aerHeadingSectionRead(text, it.mapping as AerTableMapping);')
})

test('rule key registered with no value; proposals go to Layer 4 for a person; dispatcher target catalogued; nothing dropped', () => {
  expect(M).toContain("('aer', 'heading_sections', 'Entry sentence blocks on course pages',")
  expect(M).toMatch(/'text_list', null, 3, 'pairs', /)
  expect(M).toContain("x := security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1(p_value));")
  // the key table's constraints are left as they are (the deploy refuses an "alter table ... drop")
  expect(M.split('\n').some((l) => /^alter table .* drop /i.test(l))).toBe(false)
  expect(M).not.toMatch(/insert into pipeline\.reader_rules\b/)
  expect(M).toContain("elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'heading_sections' then")
  expect(M).toContain("jsonb_build_object('reader', 'aer_section', 'extractor', v_ext, 'decider', 'person')")
  expect(M).toContain("if coalesce(i.layer3_state->>'decider', '') = 'person' then")
  expect(M).toContain("r.status = 'active' and r.kind in ('prior_qualification', 'minimum_grade')) then v_outcome := 'has_rows';")
  expect(M).toContain("'proposed',")
  expect(M).toContain("v_id := pipeline.svc_pilot_submit_nonce('coverage-sweep', jsonb_build_object('mode', 'aer_section_read', 'items', v_pages));")
  expect(M).toContain("('aer-section-read', null, 'select security.aer_section_sweep_v1()', md5('select security.aer_section_sweep_v1()'),")
  expect(M).toContain("insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)")
  // no university, course or heading word in the migration's code
  const code = M.replace(/^\s*--.*$/gm, '').replace(/'[^']*'/g, "''")
  expect(code).not.toMatch(/\b(drop table|drop function|delete from|truncate)\b/i)
  for (const w of ['Federation', 'Victoria University', 'Charles Sturt', 'Admission criteria', 'IELTS']) expect(M.replace(/^\s*--.*$/gm, '').includes(w), w).toBe(false)
})
