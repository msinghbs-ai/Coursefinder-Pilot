// Guards: CF-247 s2256 EntryClause-ReadInContainer (COORD-S1 release 447 §1, MANDATE-V743 §2 rule 3): the entry clause of a course page is read by the reader container (operation entry_clause) as the database read it, and the proofs take only its signed answer; no function reads a page clause in the database.
// Source contract on the migration (no database) and the operation itself, run as the container runs it, on invented pages. The rolled-back database proof is
// supabase/tests/s2256_entry_clause_in_container.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const dir = 'tests/fixtures/migration-parts/reader_build_20261230/', sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2256_')), 'utf8'), code = sql.replace(/^--.*$/gm, '')
const OP = 'cloudflare/reader-burst/container/ops/op-entry-clause.ts'
const RULES = ['start=Entry block', 'start_prefix=To enter', 'stop=Next block', 'or=OR', 'and=AND', 'kind:prior_qualification=finished school', 'skip=score table', 'audience=all']
async function read(text, { rules = RULES, headings = [], links = [], fee = ['\\$[0-9]'], mark = ['\\*+'], input = {} } = {}) {
  const { ops, contract } = await loadOps()
  const r = { field: 'aer', keys: { 'aer.heading_sections': rules, 'aer.clause_fee_line_patterns': fee, 'aer.clause_footnote_mark_patterns': mark } }
  return ops.runOp({ job_id: 'j', item_id: 'i', op: 'entry_clause', op_version: 1, evidence: { evidence_id: 'e', sha256: await contract.sha256Hex(text), content_type: 'text/plain', text }, rules: r,
    rule_digest: await contract.ruleDigest(r), input: { course: 'c', headings, links, ...input } }, { build: 'b', maxBytes: 1e6, maxPages: 1 })
}
const page = (...l) => ['Top 𝟙', 'Entry block', ...l, 'Next block', 'End'].join('\n')

test('the operation: the one clause of the block with its place, counted in characters', async () => {
  const t = page('score table 5', 'You finished school.', 'OR', 'You worked for two years.', 'score table 9'), a = await read(t)
  expect(a.ok).toBe(true); expect(a.unbacked_values).toEqual([])
  expect(a.result).toMatchObject({ hold: null, span: 'clause', lines: 3, closed_by: 'stop', starts: 1 })
  expect([...t].slice(a.spans[0].start, a.spans[0].end).join('')).toBe('You finished school.\nOR\nYou worked for two years.')
})
test('the operation: every hold by the name the database gave it', async () => {
  const hold = async (t, o) => { const a = await read(t, o); return a.ok ? a.result.hold : a.refusal }
  const good = page('You finished school.')
  expect(await hold(good)).toBe(null)
  for (const [t, o, want] of [
    ['nothing here', {}, 'NO_START_HEADING'], ['Entry block\nYou finished school.', {}, 'BLOCK_NOT_CLOSED'], [page('You worked.'), {}, 'NO_ENTRY_CLAUSE'],
    [page('You finished school.', 'Fee $5'), {}, 'FEE_LINE_NOT_ENTRY'], [page('You finished school.*'), {}, 'FOOTNOTE_MARK_UNRESOLVED'], [page('You finished school.*', '* a note'), {}, null],
    [page('You finished school.', 'You finished school.'), {}, 'CLAUSE_REPEATED'], [page('You finished school.', 'score table', 'And this too.'), {}, 'SKIP_LINE_INSIDE_BLOCK'],
    [page('You finished school.', 'Other heading', 'More.'), { headings: ['Other heading'] }, 'HEADING_INSIDE_BLOCK'], [page('finished school list'), { links: ['finished school list'] }, 'MENU_NOT_CLAUSE'],
    [good, { rules: [...RULES, 'domestic_marker=finished school.'] }, 'AUDIENCE_DOMESTIC'], [good, { rules: ['audience=per_course', 'international_marker=visa', ...RULES.slice(0, -1)] }, 'INTERNATIONAL_NOT_MARKED'],
    [good, { rules: [...RULES, 'max_lines=0'] }, 'BLOCK_OVER_MAX_LINES'], [good + '\n' + page('Another finished school.'), {}, 'CLAUSES_DIFFER'], [good + '\n' + good, { rules: [...RULES, 'boundaries=unique'] }, 'START_NOT_UNIQUE'],
    [good, { fee: [] }, 'CURRENCY_RULE_NOT_SET'], [good, { mark: [] }, 'FOOTNOTE_RULE_NOT_SET'], [good, { rules: ['audience=all'] }, 'NO_ENTRY_SECTION_RULE'],
    [good, { fee: ['(?x)a'] }, 'RULE_VALUE_INVALID'], [good, { input: { headings: null } }, 'REQUEST_IDENTITY_MISSING']]) expect(await hold(t, o), want + ' ' + t).toBe(want)
  const src = fs.readFileSync(OP, 'utf8').replace(/\/\/.*$/gm, '').replace(/\/\*[\s\S]*?\*\//g, '')
  expect(src).not.toMatch(/bachelor|ielts|atar|fetch\(/i)
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toContain('container/ops/op-entry-clause.ts')
})
test('the proofs take only the signed answer; no database reading and no pointer is left', () => {
  const b = sql.slice(sql.indexOf('do $edit$'), sql.indexOf('end $edit$')), added = [...b.matchAll(/\$b\$([\s\S]*?)\$b\$/g)].map((m) => m[1]).join('\n')
  expect(added).not.toMatch(/entry_clause_locate_v1|regexp_|~\*/)
  for (const k of ['NO_SIGNED_READING', 'SIGNED_READING_NOT_ON_COPY', 'a.reader_build = v_build', "substr(v_out->>'text', (v_loc->>'start')::int, (v_loc->>'length')::int) is distinct from v_loc->>'clause'"]) expect(added).toContain(k)
  expect([...b.matchAll(/\$a\$([\s\S]*?)\$a\$/g)].map((m) => m[1]).join('\n')).toContain('security.entry_clause_locate_v1(')
  expect(code).toContain("p.prosrc ~ 'entry_clause_locate_v1\\s*\\('")
  expect(code).not.toMatch(/untether_read_pointers/)
})
test('the same three rule keys; nothing dropped, set or switched; no consumer function or catalogue value; closed to the browser roles', () => {
  const src = fs.readFileSync(OP, 'utf8')
  for (const k of ['heading_sections', 'clause_fee_line_patterns', 'clause_footnote_mark_patterns']) { expect(src).toContain(`"aer.${k}"`); expect(sql).toContain(`'aer.${k}'`) }
  expect(code).not.toMatch(/\bdrop\s+|\btruncate\b|\bdelete\s+from\b|create\s+temp|alter\s+table|create\s+table|insert\s+into|reader_rule_set_v1|website_v\d_|zoho_/i)
  expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-|\b\d{6}[A-Z]\b|https?:\/\//i)
  for (const m of sql.matchAll(/^create or replace function (security\.\w+)\(/gm)) expect(sql).toMatch(new RegExp(`revoke all on function ${m[1].replace('.', '\\.')}\\([^)]*\\) from public, anon, authenticated;`))
})
test('the rolled-back test compares with the definition before, course by course, and writes through the unchanged writer', () => {
  const t = fs.readFileSync('supabase/tests/s2256_entry_clause_in_container.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', '(D)', 's2256_before_v1', 'svc_untether_op_answer_store_v1', 'NO_SIGNED_READING', 'SIGNED_READING_NOT_ON_COPY', 'CF-DBTEST-PASSED s2256']) expect(t).toContain(k)
  expect(t).not.toMatch(/create\s+temp|\b\d{6}[A-Z]\b/i)
})
