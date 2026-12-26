// Guards: CF-247 s2207 FeeSchedule-RepeatedHeading (COORD-S1 release 261 §1; name approved by COORD-S1 under the Platform Admin's 26 Dec 2026 item 2 delegation): a fee table's heading printed again word for word carries the same table on only when every line between the prints is a data line naming no other audience or year; any other text between them refuses the read as before; each listed code is counted across the joined blocks (printed twice, it is held). The same rule in fee-schedule-etl (scheduleTableScope, tableBlockProvenance) and in the container's C1 operation (tableScope), so the rolled-back comparison stays equal. No university value in code (RULE 0 §5 and §7). QA's cases are in cf-247-ondemand-fee-repeated-heading.spec.mjs.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const EDGE = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const OPS = fs.readFileSync('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts', 'utf8')
const fnBody = (src, name) => { const i = src.indexOf(`export function ${name}(`); return src.slice(i, src.indexOf('\n}\n', i)) }
let O
test.beforeAll(async () => { O = await loadOps() })

// invented schedules (no university, address or catalogue value)
const heading = 'International 2027 tuition fees per semester'
const a = 'Example One | 012345A | $13,000', b = 'Example Two | 067890B | $14,000'
const sc = { codes: ['012345A', '067890B'], fee_year: 2027, fee_period: 'semester' }
const rules = () => O.fee.compileRules({ ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS })
const scope = (rows) => O.fee.tableScope(rules(), rows, heading, sc)

test('the join rule is the same function in both readers, and both scope functions use it before refusing', () => {
  const e = fnBody(EDGE, 'repeatedHeadingJoin'), o = fnBody(OPS, 'repeatedHeadingJoin')
  expect(e.replace(/\s+/g, ' ')).toBe(o.replace(/\s+/g, ' '))
  expect(e).toContain('if (hits[k + 1] < hits[k] + width) return null;')
  expect(e).toContain('if (!rows.slice(hits[k] + width, hits[k + 1]).every((line) => isData(line) && !bad(line))) return null;')
  const st = fnBody(EDGE, 'scheduleTableScope'), tb = fnBody(EDGE, 'tableBlockProvenance'), ts = fnBody(OPS, 'tableScope')
  for (const f of [st, ts]) {
    expect(f).toMatch(/if \(hits\.length > 1\) \{[^\n]*\n\s+const joined = repeatedHeadingJoin\(rows, hits, w, [^\n]+\n\s+if \(!joined\) return fail\("heading_not_unique"\);/)
    expect(f).toContain('if (repeats.includes(end)) { end += width; continue; }')
  }
  expect(tb).toContain('if (!joined) return { ok: false, table: want, reason: "TABLE_HEADING_NOT_UNIQUE" };')
  expect(tb).toContain('!reprint(at + width + k)')
  for (const src of [fnBody(EDGE, 'repeatedHeadingJoin'), fnBody(OPS, 'repeatedHeadingJoin')]) {
    expect(src).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/|domestic|international/i)
  }
})

test('container: the heading repeated on the next page carries the table on; both codes in scope', () => {
  const one = scope([heading, a, b]), two = scope([heading, a, heading, b])
  expect(one.hold).toBeNull()
  expect(two.hold).toBeNull()
  expect(two.excluded).toEqual([])
  expect(two.table).toBe(heading)
  expect(two.rows).toEqual([heading, a, heading, b])
})

test('container: a code printed in both blocks is held, at the same or another amount; the sibling stays', () => {
  for (const again of [a, a.replace('13,000', '15,000')]) {
    const s = scope([heading, a, heading, again, b])
    expect(s.hold).toBeNull()
    expect(s.excluded).toEqual(['012345A'])
  }
})

test('container: any other text between the prints refuses the read as before', () => {
  for (const boundary of ['Domestic students', '2028 tuition fees', 'Fees per year', 'Table 2', 'Notes']) {
    expect(scope([heading, a, boundary, heading, b]).hold).toBe('heading_not_unique')
  }
  // a data row between the prints that names another year is no clean continuation either
  expect(scope([heading, a, 'Example Three | 024680C | $12,000 (2028)', heading, b]).hold).toBe('heading_not_unique')
})
