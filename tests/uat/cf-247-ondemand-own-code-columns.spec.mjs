// Guards: CF-247 release 287 §2 and §4. On-demand fee schedules must prove the named column on the row's own page and apply the amount range to that column.
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS, fakePdf } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

let O
test.beforeAll(async () => { O = await loadOps() })

const title = '2027 International tuition fees per year'
const columns = 'Course | Code | 1st term fee | 1st year fee'
const alpha = 'Bachelor of Alpha | QA01 | $15,000 | $31,000'
const beta = 'Diploma of Beta | QB02 | $21,210 | $41,820'

async function read(rows, perPage = rows.length) {
  const rules = { field: 'fees', keys: {
    ...EQUIVALENCE_RULES,
    'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS,
    'fees.schedule_own_code_cell_patterns': ['^Q[A-Z][0-9]{2}$'],
    'fees.schedule_amount_range': [12000, 150000],
  } }
  const schedule = { fee_year: 2027, fee_period: 'year', row_code: 'own_code', amount_by_header: true, amount_header: '1st year fee' }
  const text = rows.join('\n')
  const answer = await O.ops.runOp({
    op: 'fee_schedule_block', op_version: 1, job_id: 'job-columns', item_id: 'item-columns',
    evidence: { evidence_id: 'ev-columns', content_type: 'application/pdf', text, sha256: await O.contract.sha256Hex(text) },
    rules, rule_digest: await O.contract.ruleDigest(rules), input: { identity: 'reg-columns', schedule },
  }, { build: 'test-columns', maxBytes: 1 << 20, maxPages: 4, pdf: async () => fakePdf(rows, perPage) })
  expect(answer.ok).toBe(true)
  return answer
}

test('a PDF row cannot borrow the amount heading from the previous page', async () => {
  const rows = [title, columns, alpha, beta]
  const same = await read(rows)
  expect(same.result.rows.map(r => r.amount)).toEqual([31000, 41820])
  // Identical row stream, with a page break immediately before Beta.
  const split = await read(rows, 3)
  expect(split.result.rows.map(r => r.code)).toEqual(['QA01'])
  expect(split.result.excluded).toContainEqual(expect.objectContaining({ code: 'QB02', reason: 'AMOUNT_HEADING_NOT_FOUND' }))
  const repeated = await read([title, columns, alpha, title, columns, beta], 3)
  const second = repeated.result.rows.find(r => r.code === 'QB02')
  expect(second?.amount).toBe(41820)
  expect(repeated.spans.find(s => s.id === second.span)).toMatchObject({ page: 2, col: 3, text: '$41,820' })
})

test('an out-of-range term fee cannot discard a valid annual fee or stand in for it', async () => {
  const a = await read([title, columns, alpha, beta.replace('$21,210', '$9,000')])
  const row = a.result.rows.find(r => r.code === 'QB02')
  expect(row?.amount).toBe(41820)
  expect(a.spans.find(s => s.id === row.span)).toMatchObject({ col: 3, text: '$41,820' })
  const lowYear = await read([title, columns, alpha, beta.replace('$41,820', '$9,000')])
  expect(lowYear.result.rows.map(r => r.code)).toEqual(['QA01'])
  expect(lowYear.result.excluded).toContainEqual(expect.objectContaining({ code: 'QB02', reason: 'AMOUNT_UNDER_HEADING_NOT_READ' }))
})
