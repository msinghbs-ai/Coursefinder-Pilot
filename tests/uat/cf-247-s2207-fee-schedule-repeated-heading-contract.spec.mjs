// Guards: CF-247 s2207 FeeSchedule-RepeatedHeading (COORD-S1 release 261 §1, release 274 §2; name approved by COORD-S1 under the Platform Admin's 26 Dec 2026 item 2 delegation): in fee-schedule-etl a fee table's heading printed again word for word carries the same table on only when every line between the prints is a data line naming no other audience or year; any other text between them refuses the read as before; each listed code is counted across the joined blocks (printed twice, it is held). The container's C1 operation still reads repeated headings the old way until the reader cutover (release 247 §3). No university value in code (RULE 0 §5 and §7). QA's cases are in cf-247-ondemand-fee-repeated-heading.spec.mjs.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const EDGE = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const OPS = fs.readFileSync('cloudflare/reader-burst/container/ops/op-fee-schedule-block.ts', 'utf8')
const fnBody = (src, name) => { const i = src.indexOf(`export function ${name}(`); return i < 0 ? '' : src.slice(i, src.indexOf('\n}\n', i)) }
let O
test.beforeAll(async () => { O = await loadOps() })

// invented schedules (no university, address or catalogue value)
const heading = 'International 2027 tuition fees per semester'
const a = 'Example One | 012345A | $13,000', b = 'Example Two | 067890B | $14,000'
const sc = { codes: ['012345A', '067890B'], fee_year: 2027, fee_period: 'semester' }

test('fee-schedule-etl: one join rule, used by both scope functions before they refuse', () => {
  const e = fnBody(EDGE, 'repeatedHeadingJoin')
  expect(e).toContain('if (hits[k + 1] < hits[k] + width) return null;')
  expect(e).toContain('if (!rows.slice(hits[k] + width, hits[k + 1]).every((line) => isData(line) && !bad(line))) return null;')
  expect(e).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/|domestic|international/i)
  const st = fnBody(EDGE, 'scheduleTableScope'), tb = fnBody(EDGE, 'tableBlockProvenance')
  expect(st).toMatch(/if \(hits\.length > 1\) \{[^\n]*\n\s+const joined = repeatedHeadingJoin\(rows, hits, w, [^\n]+\n\s+if \(!joined\) return fail\("heading_not_unique"\);/)
  expect(st).toContain('if (repeats.includes(end)) { end += width; continue; }')
  expect(tb).toContain('if (!joined) return { ok: false, table: want, reason: "TABLE_HEADING_NOT_UNIQUE" };')
  expect(tb).toContain('!reprint(at + width + k)')
})

test('the container C1 operation is unchanged until the reader cutover: it still refuses a repeated heading', () => {
  expect(fnBody(OPS, 'repeatedHeadingJoin')).toBe('')
  const R = O.fee.compileRules({ ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS })
  expect(O.fee.tableScope(R, [heading, a, b], heading, sc).hold).toBeNull()
  expect(O.fee.tableScope(R, [heading, a, heading, b], heading, sc).hold).toBe('heading_not_unique')
})
