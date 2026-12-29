// Guards: CF-247 s2272 Reader-JsonRows (Platform Admin approval by name 26 Dec 2026; COORD-S1 release 441 section 1): a stored JSON answer or a stored spreadsheet's sheet becomes entry rows by configuration.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { LANDS, LEVELS, LEVEL_RULES, NESTED, PLAIN, PRE, RULES, SHEET, SHEET_RULES, TWICE, workbook } from '../../cloudflare/reader-burst/test/c1/json-rows-corpus.mjs'

const OPS = 'cloudflare/reader-burst/container/ops', KEY = 'test-only-signing-key'
const XLSX = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
let O
test.beforeAll(async () => { O = await loadOps() })
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
async function read(body, keys = RULES, type = 'application/json', field = 'aer') {
  const rules = { field, keys }, bin = Buffer.isBuffer(body)
  const req = { op: 'json_rows', op_version: 1, job_id: 'job-1', item_id: 'item-1', evidence: { evidence_id: 'ev-1', sha256: sha(body), content_type: type, ...(bin ? { bytes_b64: body.toString('base64') } : { text: body }) },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: {} }
  return O.contract.sign(await O.ops.runOp(req, { build: 'test-build-0001', maxBytes: 1 << 20, maxPages: 1 }), KEY)
}
const short = (a) => a.result.rows.map((r) => [r.country, r.qualification, r.outcome, r.mark ?? r.reason ?? null, r.scale ?? null])
const with_ = (k, v) => ({ ...RULES, [`aer.json_rows_${k}`]: v })

test('registered for entry only, with its closed key set; the image carries it; no catalogue value, no fetch', () => {
  expect(O.ops.OPERATIONS.json_rows).toEqual({ version: 1, field: ['aer'], keys: [
    { key: 'aer.json_rows_fields', kind: 'text_list', required: true }, { key: 'aer.json_rows_mark_patterns', kind: 'text_list', required: true },
    { key: 'aer.json_rows_split_patterns', kind: 'text_list', required: false }, { key: 'aer.json_rows_refused_patterns', kind: 'regex_list', required: false }] })
  const src = fs.readFileSync(`${OPS}/op-json-rows.ts`, 'utf8'), code = src.split('\n').filter((l) => !/^\s*\/\//.test(l)).join('\n')
  expect(code).not.toMatch(/\bindia|nepal|cbse|\bisc\b|atar|university|\.edu\b|https?:\/\/(?!schemas)|"NA"/i)
  expect(code).not.toMatch(/\bfetch\(|Deno\.|process\.env|writeFile/)
  const docker = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')
  expect(docker).toContain('container/ops/op-json-rows.ts')
  for (const m of src.matchAll(/from "\.\/(op-[a-z-]+\.ts)"/g)) expect(docker, m[1]).toContain(`container/ops/${m[1]}`)
})

test('one list, however it is printed: plain, inside a JSON string, twice, or in a page; the same rows, each value at its own place', async () => {
  const want = [['Aland', 'Leaving Paper', 'read', '70', 'percentage'], ['Bland', 'First Paper', 'read', '60', 'percentage'], ['Bland', 'Second Paper', 'read', '65.5', 'percentage'], ['Cland', 'Third Paper', 'not_accepted', null, null]]
  for (const [name, body, type] of [['plain', PLAIN, 'application/json'], ['nested', NESTED, 'text/html'], ['twice', TWICE, 'text/html'], ['pre', PRE, 'text/html']]) {
    const a = await read(body, RULES, type)
    expect(a.ok, `${name} ${a.detail}`).toBe(true)
    expect(short(a), name).toEqual(want)
    expect(a.result.counts).toEqual({ read: 3, not_accepted: 1, held: 0 })
    expect(a.result.rows[2].conditions).toEqual([{ scale: 'gpa', number: '2.9', value: 2.9, words: 'GPA 2.9' }])
    for (const s of a.spans) expect(body.slice(s.start, s.end), name).toBe(s.text)
    const span = (id) => a.spans.find((s) => s.id === id).text
    expect(span(a.result.rows[1].mark_span)).toContain('60%')
    expect(span(a.result.rows[2].mark_span)).toContain('65.5 %')
    expect(await O.contract.verify(a, KEY)).toBe(true)
  }
})

test('one name for each level: the mark line gives the country and level; a word that says not accepted is an outcome', async () => {
  const a = await read(LEVELS, LEVEL_RULES)
  expect(a.result.rows.map((r) => [r.country, r.level, r.qualification, r.outcome, r.mark ?? null])).toEqual([
    ['BL', 'one', 'Leaving Paper', 'read', '65'], ['BL', 'two', 'Leaving Paper', 'read', '70'], ['BL', 'nine', 'Leaving Paper', 'not_accepted', null]])
  const byName = await read(LEVELS.replace('"rows":[{', '"x":[{').replace('}]', '}]'), { ...LEVEL_RULES, 'aer.json_rows_fields': ['list=data.*', 'country=$key', 'qualification=x.0.title', 'mark=x.0.L1'] })
  expect(short(byName)).toEqual([['bland', 'Leaving Paper', 'read', '65', 'percentage']])
})

test('a spreadsheet: the named visible sheet, the row that prints every column, hidden rows left out, each value at its cell', async () => {
  const a = await read(SHEET, SHEET_RULES, XLSX)
  expect(a.ok, a.detail).toBe(true)
  expect(a.result).toMatchObject({ kind: 'sheet', sheet: 'Marks 2099', records: 3 })
  expect(a.result.rows.map((r) => [r.course, r.country, r.outcome, r.mark ?? r.reason ?? null, r.scale ?? null])).toEqual([
    ['Course one', 'AL', 'read', '65', 'percentage'], ['Course one', 'BL', 'read', '2.8', 'gpa'], ['Course two', 'AL', 'not_accepted', null, null], ['Course two', 'BL', 'read', '3.61', 'gpa'],
    ['Course three', 'AL', 'read', '82.5', 'percentage'], ['Course three', 'BL', 'held', 'MARK_EMPTY', null]])
  const s = a.spans.find((x) => x.id === a.result.rows[4].mark_span)
  expect(s).toMatchObject({ kind: 'cell', table: 'Marks 2099', row: 6, col: 2, text: '82.5' })
  const fields = (f) => ({ ...SHEET_RULES, 'aer.json_rows_fields': SHEET_RULES['aer.json_rows_fields'].map(f) })
  expect(await read(SHEET, fields((x) => x.replace('^Marks', '^None')), XLSX)).toMatchObject({ ok: false, refusal: 'NO_MATCH' })
  expect(await read(SHEET, fields((x) => x.replace('course=Course', 'course=Programme')), XLSX)).toMatchObject({ ok: false, refusal: 'NO_MATCH', detail: 'no row prints every configured column' })
  expect(await read(workbook([['Course', 'Aland Paper', 'Aland Paper', 'Bland Paper'], ['a', 1, 2, 3]]), SHEET_RULES, XLSX)).toMatchObject({ ok: false, refusal: 'AMBIGUOUS' })
  expect(await read(SHEET.subarray(0, SHEET.length - 60), SHEET_RULES, XLSX)).toMatchObject({ ok: false, refusal: 'NO_MATCH' })
  expect(await read(Buffer.from('not a spreadsheet at all'), SHEET_RULES, XLSX)).toMatchObject({ ok: false, refusal: 'NO_MATCH' })
})

test('held by name: alternatives that differ in number, two marks of one scale, half a number, a mark out of range, an empty field', async () => {
  const one = async (score, award = 'Paper', land = 'Aland', rules = RULES) => { const a = await read(JSON.stringify([LANDS[0], { Land: land, Award: award, Score: score }]), rules); return a.result.rows.slice(1).map((r) => [r.outcome, r.reason ?? r.mark]) }
  expect(await one('60%<br>65%')).toEqual([['held', 'ALTERNATIVES_DIFFER']])
  expect(await one('60%', 'A<br>Either<br>B')).toEqual([['held', 'ALTERNATIVES_DIFFER']])
  expect(await one('60% to 70%')).toEqual([['held', 'TWO_MARKS_OF_ONE_SCALE']])
  expect(await one('60% and again 60%')).toEqual([['read', '60']])
  expect(await one('160%')).toEqual([['held', 'MARK_OUT_OF_RANGE']])
  expect(await one('good marks')).toEqual([['held', 'MARK_NOT_READ']])
  expect(await one('')).toEqual([['held', 'MARK_EMPTY']])
  expect(await one('60%', '')).toEqual([['held', 'QUALIFICATION_EMPTY']])
  expect(await one('60%', 'Paper', null)).toEqual([['held', 'COUNTRY_EMPTY']])
  expect(await one('72.50%', 'Paper', 'Aland', with_('mark_patterns', ['percentage=([0-9])', 'gpa=GPA ([0-9])']))).toEqual([['held', 'MARK_CUT']])
})

test('refused whole: broken JSON, a name printed twice, a path that is no list, wrong or unknown configuration, another file type', async () => {
  const no = async (body, keys, type) => { const a = await read(body, keys, type); return a.ok ? 'read' : a.refusal }
  expect(await no(PLAIN.slice(0, -2))).toBe('NO_MATCH')
  expect(await no(PLAIN + ' x')).toBe('NO_MATCH')
  expect(await no('[{"Land":"a","Land":"b","Award":"c","Score":"60%"}]')).toBe('AMBIGUOUS')
  expect(await no(PLAIN, with_('fields', ['list=rows', ...RULES['aer.json_rows_fields'].slice(1)]))).toBe('NO_MATCH')
  expect(await no('"only words"')).toBe('NO_MATCH')
  for (const f of [['country=Land', 'qualification=Award', 'mark=Score'], ['list=', 'sheet=x', 'country=Land', 'qualification=Award', 'mark=Score'], ['list=', 'country=Land', 'mark=Score'], ['list=', 'country=Land', 'qualification=Award'],
    ['list=', 'place=Land', 'country=Land', 'qualification=Award', 'mark=Score'], ['list=', 'mark:scale=stars=Score', 'country=Land', 'qualification=Award']]) expect(await no(PLAIN, with_('fields', f)), f.join(' ')).toBe('RULE_VALUE_INVALID')
  expect(await no(PLAIN, with_('mark_patterns', ['percentage=[0-9]+']))).toBe('RULE_VALUE_INVALID')
  expect(await no(PLAIN, with_('mark_patterns', ['stars=([0-9]+)']))).toBe('RULE_VALUE_INVALID')
  expect(await no(PLAIN, { ...RULES, 'aer.other': ['x'] })).toBe('RULE_KEY_UNKNOWN')
  expect(await no(PLAIN, RULES, 'application/pdf')).toBe('CONTENT_TYPE_UNSUPPORTED')
})
