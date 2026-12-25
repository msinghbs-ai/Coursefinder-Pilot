// Guards: CF-247 s2189 (COORD-S1 release 212 §2 case 4, Untether-Core): fees.schedule_not_fee_year_patterns is a generic optional key registered with no value; the fee-schedule block takes the phrases a university's own value names out of a line before reading its years, in provenWindows, boundary and the row check only; with no value nothing reads differently; a cohort year still bounds; Rule 0 §2, §4 and §5.
import fs from 'node:fs'
import crypto from 'node:crypto'
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import * as E from '../../scripts/untether/equivalence.mjs'

const MIG = fs.readFileSync('supabase/migrations/20261217227000_cf247_s2189_fee_not_fee_year_key.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2189_fee_not_fee_year_key.sql', 'utf8')
const SRC = fs.readFileSync('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts', 'utf8')
const KEY = 'fees.schedule_not_fee_year_patterns'
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex')
let O
test.beforeAll(async () => { O = await loadOps() })

// invented schedule (no university, address or catalogue value): table 1's only heading prints an issue date beside the fee year (case 4's shape);
// table 2 sits under a cohort heading of another year, which must still bound; table 3's heading is clean, so the schedule-level year proof
// (yearContext, today's reading, unchanged) passes as it does for case 4, whose rows reach bindRows and stop OTHER_YEAR.
const MD = ['# Example Institute', '', '2027 International Indicative Annual Tuition Fees November 2026', '', '| Program | Code | Annual fee |', '|---|---|---|',
  '| Bachelor of Alpha | 000001A | $41,000 |', '| Bachelor of Beta | 000002B | $42,500 |', '', 'Students commencing February 2026', '',
  '| Program | Code | Annual fee |', '|---|---|---|', '| Master of Gamma | 000003C | $38,000 |', '', 'Table 3 Postgraduate', '',
  '2027 International Indicative Annual Tuition Fees', '', '| Program | Code | Annual fee |', '|---|---|---|', '| Master of Delta | 000004D | $36,000 |'].join('\n')
const request = (extra) => {
  const rules = { field: 'fees', keys: { ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS, ...extra } }
  return { op: 'fee_schedule_block', op_version: 1, job_id: 's2189', item_id: 's2189', evidence: { evidence_id: 's2189', sha256: sha(MD), content_type: 'text/markdown',
    bytes_b64: Buffer.from(MD).toString('base64') }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: { identity: 's2189', schedule: { fee_year: 2027, fee_period: 'year' } } }
}
const CTX = { build: 's2189', maxBytes: 1 << 20, maxPages: 10 }

test('the key is registered once, optional, with no value; the migration carries no catalogue value and its housekeeping lines', () => {
  expect(MIG).toMatch(/\('fees', 'schedule_not_fee_year_patterns', '(?:[^']|'')+',\s*'(?:[^']|'')+',\s*'regex_list', null, 0,/)
  expect(MIG).toContain('on conflict do nothing;')
  expect(MIG).toMatch(/^-- Replaces: /m)
  expect(MIG).toMatch(/^-- Retires: nothing/m)
  expect(MIG).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set_v1\(|drop |delete from /i)
  // the key's own statement holds no month or year (the intake writer of part (iv) below keeps its existing technical constants)
  const KEYSQL = MIG.slice(MIG.indexOf('insert into pipeline.reader_rule_keys'), MIG.indexOf('on conflict do nothing;'))
  expect(KEYSQL.length).toBeGreaterThan(0)
  expect(KEYSQL).not.toMatch(/\b(January|February|March|April|May|June|July|August|September|October|November|December)\b/)
  expect(KEYSQL).not.toMatch(/\b20[0-9]{2}\b(?!.*s2189)/)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2189")
  // the operation declares it (optional) and the harness reads it with the operation's other keys
  expect(O.fee.KEYS).toContainEqual({ key: KEY, kind: 'regex_list', required: false })
  expect(E.FEE_KEYS).toContain(KEY)
})

test('read only where release 212 §2 names it: provenWindows, boundary and the row check', () => {
  const uses = [...SRC.matchAll(/feeYearsIn\(R, ([a-zA-Z]+)\)/g)].map((m) => m[1])
  expect(uses).toEqual(['docLine', 'text', 'line', 'raw'])
  expect(SRC).toContain('notYear: rxs(keys["fees.schedule_not_fee_year_patterns"], "gi"),')
  // no phrase, month or year form is held in code for it
  expect(SRC).toContain('const feeYearsIn = (R: FeeRules, t: string) => yearsIn(R.notYear.reduce((x, p) => x.replace(p, " "), t));')
})

test('with no value nothing changes; with the university\'s phrase the issue-date heading proves its table, and a cohort year still bounds', async () => {
  // today (no value): the issue date fails table 1's heading and the same line stops its rows as OTHER_YEAR (case 4)
  const a = await O.ops.runOp(request({}), CTX)
  expect(a.ok).toBe(true)
  expect(a.result.rows.map((r) => r.code)).toEqual(['000004D'])
  expect(a.result.excluded.map((x) => [x.code, x.reason])).toEqual([['000001A', 'OTHER_YEAR'], ['000002B', 'OTHER_YEAR'], ['000003C', 'OTHER_YEAR']])
  const b = await O.ops.runOp(request({ [KEY]: ['November\\s+2026'] }), CTX)
  expect(b.ok).toBe(true)
  expect(b.result.rows.map((r) => [r.code, r.amount])).toEqual([['000001A', 41000], ['000002B', 42500], ['000004D', 36000]])
  // the cohort heading names another year and is not the configured phrase: the row under it is never bound to the 2027 heading
  expect(b.result.excluded.map((x) => [x.code, x.reason])).toEqual([['000003C', 'OTHER_YEAR']])
  // a value that takes out the fee year itself proves nothing (fails closed)
  const c = await O.ops.runOp(request({ [KEY]: ['\\b2027\\b'] }), CTX)
  expect(c.ok).toBe(true)
  expect(c.result.rows).toEqual([])
})
