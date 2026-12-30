// Guards: CF-247 s2348 EntryClause-CarriageReturnIsBlank (COORD-S1 release 587): a page whose lines end with a carriage return gives the same entry clause, or the same hold, as the page without them,
// in the container as in the database; the stored words are not changed.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const sql = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2348_entry_clause_carriage_return.sql')), 'utf8')
const RULES = ['start=Entry block', 'start_prefix=To enter', 'stop=Next block', 'or=OR', 'kind:prior_qualification=finished school', 'skip=score table', 'audience=all']
async function read(text, headings = [], links = []) {
  const { ops, contract } = await loadOps()
  const r = { field: 'aer', keys: { 'aer.heading_sections': RULES, 'aer.clause_fee_line_patterns': ['\\$[0-9]'], 'aer.clause_footnote_mark_patterns': ['\\*+'] } }
  const a = await ops.runOp({ job_id: 'j', item_id: 'i', op: 'entry_clause', op_version: 1, evidence: { evidence_id: 'e', sha256: await contract.sha256Hex(text), content_type: 'text/plain', text }, rules: r,
    rule_digest: await contract.ruleDigest(r), input: { course: 'c', headings, links } }, { build: 'b', maxBytes: 1e6, maxPages: 1 })
  return a.ok ? { hold: a.result.hold, words: a.spans[0] ? [...text].slice(a.spans[0].start, a.spans[0].end).join('') : null, unbacked: a.unbacked_values } : { hold: a.refusal, words: null, unbacked: [] }
}
const page = (...l) => ['Top', 'Entry block', ...l, 'Next block', 'End'].join('\n'), cr = (t) => t.replaceAll('\n', '\r\n')

for (const [name, t, h, l, want] of [
  ['a clause with empty lines', page('You finished school.', '', '', 'OR', 'You worked.'), [], [], null], ['spaces before the mark', page('You finished school.  ', 'And more. '), [], [], null],
  ['a real repeat', page('You finished school.', '', 'You finished school.'), [], [], 'CLAUSE_REPEATED'], ['a skip line inside', page('You finished school.', 'score table', 'More.'), [], [], 'SKIP_LINE_INSIDE_BLOCK'],
  ['a heading inside', page('You finished school.', 'Other heading', 'More.'), ['Other heading\r'], [], 'HEADING_INSIDE_BLOCK'], ['a menu', page('finished school list'), [], ['finished school list'], 'MENU_NOT_CLAUSE'],
  ['a fee line', page('You finished school.', 'Fee $5'), [], [], 'FEE_LINE_NOT_ENTRY'], ['a note with its mark', page('You finished school.*', '* a note'), [], [], null], ['a mark with no note', page('You finished school.*'), [], [], 'FOOTNOTE_MARK_UNRESOLVED'],
]) test('the same answer with and without carriage returns: ' + name, async () => {
  const a = await read(t, h, l), b = await read(cr(t), h, l)
  expect(a.hold).toBe(want); expect(b.hold).toBe(want); expect(b.unbacked).toEqual([])
  if (want === null) { expect(b.words).toBe(cr(a.words)); expect(b.words.endsWith('\r')).toBe(false) }
})

test('the database takes the same step at the same places, once each, and nothing else changes', () => {
  expect(sql.match(/btrim\(v_lines\[[a-z_]+\], E' \\r'\)/g)?.length).toBe(4)
  expect(sql).toContain("length(rtrim(v_lines[z], E'\\r'))")
  expect(sql).toContain('is not found % times')
  expect(sql.replace(/^\s*--.*$/gm, '')).not.toMatch(/insert into|update |delete |drop /i)
  const op = fs.readFileSync('cloudflare/reader-burst/container/ops/op-entry-clause.ts', 'utf8')
  expect(op).toContain('const line = (s: string) => s.replace(/^[ \\r]+|[ \\r]+$/g, "");')
  expect(op).not.toMatch(/btrim\(raw\[/)
})
