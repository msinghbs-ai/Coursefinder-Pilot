// Guards: CF-247 s2272 Reader-JsonRows (Platform Admin approval by name 26 Dec 2026; COORD-S1 release 441 section 1): a stored JSON answer or a stored spreadsheet's sheet becomes entry rows by configuration.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { LANDS, LEVELS, LEVEL_RULES, NESTED, PLAIN, PRE, RULES, SHEET, SHEET_RULES, TWICE, workbook } from '../../cloudflare/reader-burst/test/c1/json-rows-corpus.mjs'

const OPS = 'cloudflare/reader-burst/container/ops'
let J, E
test.beforeAll(async () => { J = (await loadOps()).jsonRows; E = await import(pathToFileURL('supabase/functions/coverage-sweep/entry.ts').href) })
const read = (body, records = RULES) => J.answer(records, Buffer.isBuffer(body) ? new Uint8Array(body) : new TextEncoder().encode(body), 1 << 20)
const short = (a) => a.result.rows.map((r) => [r.country, r.qualification, r.outcome, r.mark ?? r.reason ?? null, r.scale ?? null])
const with_ = (k, v) => ({ ...RULES, [k]: v })

test('a mapping shape of the entry route: the image carries it; no catalogue value, no fetch; an unknown setting is refused', async () => {
  const src = fs.readFileSync(`${OPS}/op-json-rows.ts`, 'utf8'), code = src.split('\n').filter((l) => !/^\s*\/\//.test(l)).join('\n')
  expect(code).not.toMatch(/\bindia|nepal|cbse|\bisc\b|atar|university|\.edu\b|https?:\/\/(?!schemas)|"NA"/i)
  expect(code).not.toMatch(/\bfetch\(|Deno\.|process\.env|writeFile/)
  const docker = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')
  expect(docker).toContain('container/ops/op-json-rows.ts')
  for (const m of src.matchAll(/from "\.\/(op-[a-z-]+\.ts)"/g)) expect(docker, m[1]).toContain(`container/ops/${m[1]}`)
  const server = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
  expect(server.indexOf('j.mapping?.shape === "json_rows"')).toBeLessThan(server.indexOf('if (isPdf) {\n        const aliases0'))
  expect(server).toContain('entryMatrixParsed(e.answer, e.text,')
  expect(fs.readFileSync(`${OPS}/op-index.ts`, 'utf8')).not.toContain('json')  // no second way in
})

test('one list, however it is printed: plain, inside a JSON string, twice, or in a page; the same rows, each value at its own place', async () => {
  const want = [['Aland', 'Leaving Paper', 'read', '70', 'percentage'], ['Bland', 'First Paper', 'read', '60', 'percentage'], ['Bland', 'Second Paper', 'read', '65.5', 'percentage'], ['Cland', 'Third Paper', 'not_accepted', null, null]]
  for (const [name, body] of [['plain', PLAIN], ['nested', NESTED], ['twice', TWICE], ['pre', PRE]]) {
    const a = await read(body)
    expect(a.ok, `${name} ${a.detail}`).toBe(true)
    expect(short(a), name).toEqual(want)
    expect(a.result.counts).toEqual({ read: 3, not_accepted: 1, held: 0, set_aside: 0 })
    expect(a.result.rows[2].conditions).toEqual([{ scale: 'gpa', number: '2.9', value: 2.9, words: 'GPA 2.9' }])
    for (const s of a.spans) expect(body.slice(s.start, s.end), name).toBe(s.text)
    const span = (id) => a.spans.find((s) => s.id === id).text
    expect(span(a.result.rows[1].mark_span)).toContain('60%')
    expect(span(a.result.rows[2].mark_span)).toContain('65.5 %')
  }
})

test('one name for each level: the mark line gives the country and level; a word that says not accepted is an outcome', async () => {
  const a = await read(LEVELS, LEVEL_RULES)
  expect(a.result.rows.map((r) => [r.country, r.level, r.qualification, r.outcome, r.mark ?? null])).toEqual([
    ['BL', 'one', 'Leaving Paper', 'read', '65'], ['BL', 'two', 'Leaving Paper', 'read', '70'], ['BL', 'nine', 'Leaving Paper', 'not_accepted', null]])
  const byName = await read(LEVELS.replace('"rows":[{', '"x":[{').replace('}]', '}]'), { ...LEVEL_RULES, fields: ['list=data.*', 'country=$key', 'qualification=x.0.title', 'mark=x.0.L1'] })
  expect(short(byName)).toEqual([['bland', 'Leaving Paper', 'read', '65', 'percentage']])
})

test('a spreadsheet: the named visible sheet, the row that prints every column, hidden rows left out, each value at its cell', async () => {
  const a = await read(SHEET, SHEET_RULES)
  expect(a.ok, a.detail).toBe(true)
  expect(a.result).toMatchObject({ kind: 'sheet', sheet: 'Marks 2099', records: 3 })
  expect(a.result.rows.map((r) => [r.course, r.country, r.outcome, r.mark ?? r.reason ?? null, r.scale ?? null])).toEqual([
    ['Course one', 'AL', 'read', '65', 'percentage'], ['Course one', 'BL', 'read', '2.8', 'gpa'], ['Course two', 'AL', 'not_accepted', null, null], ['Course two', 'BL', 'read', '3.61', 'gpa'],
    ['Course three', 'AL', 'read', '82.5', 'percentage'], ['Course three', 'BL', 'held', 'MARK_EMPTY', null]])
  const s = a.spans.find((x) => x.id === a.result.rows[4].mark_span)
  expect(s).toMatchObject({ kind: 'cell', table: 'Marks 2099', row: 6, col: 2, text: '82.5' })
  const fields = (f) => ({ ...SHEET_RULES, fields: SHEET_RULES.fields.map(f) })
  expect(await read(SHEET, fields((x) => x.replace('^Marks', '^None')))).toMatchObject({ ok: false, refusal: 'NO_MATCH' })
  expect(await read(SHEET, fields((x) => x.replace('course=Course', 'course=Programme')))).toMatchObject({ ok: false, refusal: 'NO_MATCH', detail: 'no row prints every configured column' })
  expect(await read(workbook([['Course', 'Aland Paper', 'Aland Paper', 'Bland Paper'], ['a', 1, 2, 3]]), SHEET_RULES)).toMatchObject({ ok: false, refusal: 'AMBIGUOUS' })
  expect(await read(SHEET.subarray(0, SHEET.length - 60), SHEET_RULES)).toMatchObject({ ok: false, refusal: 'NO_MATCH' })
  expect(await read(Buffer.from('PK but not a spreadsheet at all'), SHEET_RULES)).toMatchObject({ ok: false, refusal: 'NO_MATCH' })
  expect(await read('[{}]', SHEET_RULES)).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', detail: 'a JSON answer needs list=' })  // the file type is judged on its bytes
})

test('held by name: alternatives that differ in number, two marks of one scale, half a number, a mark out of range, an empty field', async () => {
  const one = async (score, award = 'Paper', land = 'Aland', rules = RULES) => { const a = await read(JSON.stringify([LANDS[0], { Land: land, Award: award, Score: score }]), rules); return a.result.rows.slice(1).map((r) => [r.outcome, r.reason ?? r.mark]) }
  expect(await one('60%<br>65%')).toEqual([['held', 'ALTERNATIVES_DIFFER']])
  expect(await one('60%', 'A<br>Either<br>B')).toEqual([['held', 'ALTERNATIVES_DIFFER']])
  // a printed range is never one mark, whichever end the pattern takes and wherever its percent sign stands (S1-Acceptance 30 Dec 01:23)
  for (const s of ['60% to 70%', '55 - 60%', '55-60%', '55% - 60%', '55 \u2013 60%', '55% \u2014 60%', '55 to 60%', 'Between 55 and 60%', '55\u00a0-\u00a060%', '60% - 65']) expect(await one(s), s).toEqual([['held', 'MARK_IS_A_RANGE']])
  expect(await one('GPA 2.8 - 3.0', 'Paper', 'Aland', with_('marks', ['gpa=GPA ([0-9.]+)']))).toEqual([['held', 'MARK_IS_A_RANGE']])
  for (const s of ['60% - with honours', 'Minimum - 60%', '60% or above, to be certified', 'at least 60% (Year 12)']) expect(await one(s), s).toEqual([['read', '60']])
  expect(await one('60% Paper 60%', 'Paper', 'Aland', with_('marks', ['percentage=60% Paper ([0-9.]+)%']))).toEqual([['read', '60']])  // the number at the group's own place, not the first one like it
  expect(await one('60%; 70%')).toEqual([['held', 'TWO_MARKS_OF_ONE_SCALE']])
  expect(await one('60% and again 60%')).toEqual([['read', '60']])
  expect(await one('160%')).toEqual([['held', 'MARK_OUT_OF_RANGE']])
  expect(await one('good marks')).toEqual([['held', 'MARK_NOT_READ']])
  expect(await one('')).toEqual([['held', 'MARK_EMPTY']])
  expect(await one('60%', '')).toEqual([['held', 'QUALIFICATION_EMPTY']])
  expect(await one('60%', 'Paper', null)).toEqual([['held', 'COUNTRY_EMPTY']])
  expect(await one('72.50%', 'Paper', 'Aland', with_('marks', ['percentage=([0-9])', 'gpa=GPA ([0-9])']))).toEqual([['held', 'MARK_CUT']])
})

test('one refusal printed for a field with several qualifications is the outcome of each', async () => {
  const a = await read(JSON.stringify([LANDS[0], { Land: 'Bland', Award: '<p>First Paper</p><p>Either</p><p>Second Paper</p>', Score: 'not taken here' }]))
  expect(short(a).slice(1)).toEqual([['Bland', 'First Paper', 'not_accepted', null, null], ['Bland', 'Second Paper', 'not_accepted', null, null]])
})

test('refused whole: broken JSON, a name printed twice, a path that is no list, wrong or unknown configuration, another file type', async () => {
  const no = async (body, records) => { const a = await read(body, records); return a.ok ? 'read' : a.refusal }
  expect(await no(PLAIN.slice(0, -2))).toBe('NO_MATCH')
  expect(await no(PLAIN + ' x')).toBe('NO_MATCH')
  expect(await no('[{"Land":"a","Land":"b","Award":"c","Score":"60%"}]')).toBe('AMBIGUOUS')
  expect(await no(PLAIN, with_('fields', ['list=rows', ...RULES.fields.slice(1)]))).toBe('NO_MATCH')
  expect(await no('"only words"')).toBe('NO_MATCH')
  for (const f of [['country=Land', 'qualification=Award', 'mark=Score'], ['list=', 'sheet=x', 'country=Land', 'qualification=Award', 'mark=Score'], ['list=', 'country=Land', 'mark=Score'], ['list=', 'country=Land', 'qualification=Award'],
    ['list=', 'place=Land', 'country=Land', 'qualification=Award', 'mark=Score'], ['list=', 'mark:scale=stars=Score', 'country=Land', 'qualification=Award']]) expect(await no(PLAIN, with_('fields', f)), f.join(' ')).toBe('RULE_VALUE_INVALID')
  expect(await no(PLAIN, with_('marks', ['percentage=[0-9]+']))).toBe('RULE_VALUE_INVALID')
  expect(await no(PLAIN, with_('marks', ['stars=([0-9]+)']))).toBe('RULE_VALUE_INVALID')
  expect(await no(PLAIN, { ...RULES, other: ['x'] })).toBe('RULE_VALUE_INVALID')
  expect(await no('%PDF-1.7')).toBe('CONTENT_TYPE_UNSUPPORTED')
})

const REFS = [{ a2: 'AL', name: 'Aland' }, { a2: 'BL', name: 'Bland' }, { a2: 'CL', name: 'Cland' }].map((x) => ({ ...x, names: [x.name], aliases: [] }))
const MAP = { shape: 'json_rows', records: RULES, study_level: 'Undergraduate' }
test('the entry route: each mark goes through the unchanged parser, quoted as printed; what gives no row is named and makes the read incomplete', async () => {
  const e = J.entryAnswer((await read(PLAIN)).result.rows, MAP, REFS)
  const p = E.entryMatrixParsed(e.answer, e.text, Object.assign([], { forms: [] }), {})
  expect(p.dropped).toEqual([])
  expect(p.rows.map((r) => [r.country_code, r.qualification_name, r.min_grade, r.min_value, r.grade_scale, r.study_level])).toEqual([
    ['AL', 'Leaving Paper', '70%', 70, 'percentage', 'Undergraduate'], ['BL', 'First Paper', '60%', 60, 'percentage', 'Undergraduate'], ['BL', 'Second Paper', '65.5 %', 65.5, 'percentage', 'Undergraduate']])
  expect(p.rows[2].quote).toBe('Bland | Second Paper | Board two: 65.5 % (GPA 2.9)')
  expect(p.rows[2].conditions.further).toEqual([{ scale: 'gpa', value: '2.9', words: 'GPA 2.9' }])
  expect(e.dropped).toEqual([{ reason: 'not_accepted', country: 'Cland', quote: 'Cland | Third Paper | not taken here' }])
  expect(e.completeness).toMatchObject({ status: 'complete', expected: 4, matched: 3 })
  // held marks and unknown countries are named, and the read is not complete
  const h = J.entryAnswer((await read(JSON.stringify([...LANDS, { Land: 'Nowhere', Award: 'Paper', Score: '50%' }, { Land: 'Aland', Award: 'Other', Score: 'good marks' }]))).result.rows, MAP, REFS)
  expect(h.dropped.map((d) => d.reason)).toEqual(['not_accepted', 'unknown_country', 'held_mark_not_read'])
  expect(h.completeness.status).toBe('incomplete')
  // a long printed field: the quote stays within the width and still holds the mark
  const long = J.entryAnswer((await read(JSON.stringify([{ Land: 'Aland', Award: 'Paper', Score: `${'words '.repeat(80)}then 61% at last` }]))).result.rows, MAP, REFS)
  expect(long.answer.rows[0].quote).toBe('61% at last')
  expect(E.entryMatrixParsed(long.answer, long.text, Object.assign([], { forms: [] }), {}).rows).toHaveLength(1)
})

test('levels and courses: a level takes its study level only from the mapping; a course column names the course', async () => {
  const rows = (await read(LEVELS, LEVEL_RULES)).result.rows
  const e = J.entryAnswer(rows, { shape: 'json_rows', records: LEVEL_RULES, levels: [{ header_contains: 'One', study_level: 'Diploma' }] }, REFS)
  expect(e.answer.rows.map((r) => [r.study_level, r.min_value, r.conditions.level_label])).toEqual([['Diploma', 65, 'one']])
  expect(e.dropped.map((d) => d.reason)).toEqual(['level_not_mapped', 'not_accepted'])
  // a level that is an entry band: its rows carry the band, proved by the field's own printed name; words the mapping fixes are never in a quote
  const band = J.entryAnswer(rows, { shape: 'json_rows', records: LEVEL_RULES, levels: [{ header_contains: 'one', study_level: 'Diploma', band: '1' }, { header_contains: 'two', study_level: 'Diploma', band: '7' }, { header_contains: 'nine', study_level: 'Diploma', band: '9' }] }, REFS)
  expect(band.answer.rows.map((r) => [r.benchmark_band, r.quote])).toEqual([['1', 'Leaving Paper | L1 | 65%'], ['7', 'Leaving Paper | L2 | 70%']])
  const bp = E.entryMatrixParsed(band.answer, band.text, Object.assign([], { forms: [] }), {})
  expect([bp.rows.map((r) => r.benchmark_band), bp.dropped.map((d) => d.reason)]).toEqual([['1'], ['band_not_in_quote']])
  const s = J.entryAnswer((await read(SHEET, SHEET_RULES)).result.rows, { shape: 'json_rows', records: SHEET_RULES, study_level: 'Undergraduate' }, REFS)
  const p = E.entryMatrixParsed(s.answer, s.text, Object.assign([], { forms: [] }), {})
  expect(p.rows[0].quote).toBe('Course one | Aland Paper | 65')
  expect(p.rows.map((r) => [r.course_name, r.country_code, r.min_value, r.grade_scale])).toEqual([['Course one', 'AL', 65, 'percentage'], ['Course one', 'BL', 2.8, 'gpa'], ['Course two', 'BL', 3.61, 'gpa'], ['Course three', 'AL', 82.5, 'percentage']])
  for (const [m, why] of [[{ ...MAP, study_level: '' }, 'study_level'], [{ ...MAP, levels: [] }, 'levels'], [{ ...MAP, audience: 'domestic' }, 'international'], [{ ...MAP, records: undefined }, 'list='], [{ ...MAP, records: { ...RULES, marks: [] } }, 'marks']]) expect(J.jsonRowsProblem(m)).toContain(why)
  expect(J.jsonRowsProblem(MAP)).toBe(null)
})

const DATA = JSON.stringify({ aland: [{ name: 'Leaving Paper', gpa: '70%' }, { name: 'World Paper', gpa: '33' }], bland: [{ name: 'First Paper', gpa: 'NA' }] })
const page = (script, more = '') => `<!doctype html><html><body><div class="box calc"><script type="text/javascript">var a = 1;\n${script}\nrun();</script></div>${more}<p>DATA.x = {}</p></body></html>`
const SCRIPT_RULES = { fields: ['script=window.DATA', 'within=.calc', 'list=*', 'country=$key', 'qualification=name', 'mark:only=^(Leaving|First)=gpa', 'mark:scale=points;only=^World=gpa'], marks: ['percentage=([0-9.]+)%', 'points=^([0-9]+)$'], refused: ['^NA$'] }
test('a page script: the JSON assigned to one name is read, never run; each row keeps its place; the key names the country', async () => {
  const body = page(`window.DATA = ${DATA};`), a = await read(body, SCRIPT_RULES)
  expect(a.ok, a.detail).toBe(true)
  expect(short(a)).toEqual([['aland', 'Leaving Paper', 'read', '70', 'percentage'], ['aland', 'World Paper', 'read', '33', 'points'], ['bland', 'First Paper', 'not_accepted', null, null]])
  for (const s of a.spans) expect(body.slice(s.start, s.end)).toBe(s.text)
  expect(short(await read(page(`window.DATA=${DATA}`).replace('\nrun();', ''), SCRIPT_RULES))).toHaveLength(3)  // the value may end the script
  const no = async (b, r = SCRIPT_RULES) => { const x = await read(b, r); return x.ok ? 'read' : x.refusal }
  expect(await no(page(`window.DATA = ${DATA.slice(0, -3)};`))).toBe('NO_MATCH')  // broken
  expect(await no(page(`window.DATA = ${DATA};`).split('run();')[0])).toBe('NO_MATCH')  // cut off
  expect(await no(page(`window.DATA = ${DATA}.concat(1);`))).toBe('NO_MATCH')  // more than the value
  expect(await no(page('window.DATA = { aland: [] };'))).toBe('NO_MATCH')  // a script's own notation is not JSON
  expect(await no(page('window.DATA = load();'))).toBe('NO_MATCH')
  expect(await no(page(`window.DATA = ${DATA}; window.DATA = {};`))).toBe('AMBIGUOUS')
  expect(await no(page(`other.window.DATA = ${DATA};`))).toBe('NO_MATCH')
  expect(await no(page(`if (window.DATA == ${DATA});`))).toBe('NO_MATCH')
  expect(await no(page('', `<script>window.DATA = ${DATA};</script>`))).toBe('NO_MATCH')  // outside the named element
  expect(await no(page(`window.DATA = ${DATA};`, '<i class="calc"></i>'))).toBe('AMBIGUOUS')
  for (const f of [['script=window.DATA', 'country=a', 'qualification=b', 'mark=c'], ['within=.x', 'list=', 'country=a', 'qualification=b', 'mark=c'], ['script=a b', 'list=', 'country=a', 'qualification=b', 'mark=c'], ['script=a', 'within=div p', 'list=', 'country=a', 'qualification=b', 'mark=c']])
    expect(await no(PLAIN, { ...RULES, fields: f }), f.join(' ')).toBe('RULE_VALUE_INVALID')
})

test('an assignment that is not code is no assignment: comments, quoted texts, patterns, a commented-out script, another script type', async () => {
  const one = `window.DATA = ${DATA};`, other = `window.DATA = ${DATA.replace(/70/g, '71')};`, rows = async (html) => { const a = await read(html, SCRIPT_RULES); return a.ok ? short(a) : a.refusal }
  const want = await rows(page(one))
  expect(want).toHaveLength(3)
  for (const aside of [`// ${other}`, `/* ${other} */`, `<!-- ${other}`, `var s = 'window.DATA = {}';`, 'var s = `window.DATA = {}`;', 'var s = "a\\"window.DATA = {}";', 'var p = /window.DATA = "/;', 'var q = 4 / 2; var r = 8 / 2;']) {
    expect(await rows(page(`${aside}\n${one}`)), aside.slice(0, 30)).toEqual(want)  // beside the real one: set aside, and the real one is read
    if (aside.includes('window')) expect(await rows(page(aside)), aside.slice(0, 30)).toBe('NO_MATCH')  // the only one: nothing is read
  }
  expect(await rows(page('', '').replace('</script>', `</script><!-- <script>${one}</script> -->`))).toBe('NO_MATCH')
  expect(await rows(page(one).replace('text/javascript', 'text/template'))).toBe('NO_MATCH')
  expect(await rows(page(`${one}\n${other}`))).toBe('AMBIGUOUS')
  for (const broken of ['var s = "open', '/* open', 'var s = `a ${"b"} c`;']) expect(await rows(page(`${broken}\n${one}`)), broken).toBe('NO_MATCH')  // what cannot be told apart is not read
})

test('one property of an object that is a script\'s own notation: the value alone is whole JSON, the name printed once in that script (release 445 section 2)', async () => {
  const obj = (inner) => `var Page = { title: 'x', run: function () { return 1 }, ${inner}, last: undefined };`, rules = { ...SCRIPT_RULES, fields: SCRIPT_RULES.fields.map((f) => f === 'script=window.DATA' ? 'property=marks' : f) }
  const rows = async (html, r = rules) => { const a = await read(html, r); return a.ok ? short(a) : a.refusal }
  const want = await rows(page(`window.DATA = ${DATA};`), SCRIPT_RULES)
  for (const key of ['marks', '"marks"', "'marks'"]) expect(await rows(page(obj(`${key}: ${DATA}`))), key).toEqual(want)
  const a = await read(page(obj(`"marks": ${DATA}`)), rules)
  for (const s of a.spans) expect(page(obj(`"marks": ${DATA}`)).slice(s.start, s.end)).toBe(s.text)  // each value at its place in the stored page
  expect(await rows(page(`Page = { "marks": ${DATA} };`), { ...rules, fields: ['script=Page', ...rules.fields] })).toEqual(want)
  expect(await rows(page(`Other = { "marks": ${DATA} };`), { ...rules, fields: ['script=Page', ...rules.fields] })).toBe('NO_MATCH')
  expect(await rows(page(obj(`marks: ${DATA}, more: { marks: 1 }`)))).toBe('AMBIGUOUS')
  expect(await rows(page(`// marks\n${obj(`marks: ${DATA}`)}`))).toBe('AMBIGUOUS')  // printed twice, wherever it stands
  expect(await rows(page(obj("marks: { aland: [] }")))).toBe('NO_MATCH')  // the value is a script's own notation too
  expect(await rows(page(`/* { marks: ${DATA} } */`))).toBe('NO_MATCH')
  expect(await rows(page(`var a = ok ? marks : 1;`))).toBe('NO_MATCH')
  expect(await rows(page(obj('bookmarks: {}')))).toBe('NO_MATCH')
  expect(await rows(page(obj(`marks: ${DATA.slice(0, -3)}`)))).toBe('NO_MATCH')
})

test('alternatives are never paired against their own names; one mark with two different conditions is held, not merged', async () => {
  const list = (q, m) => JSON.stringify([{ land: 'Aland', name: q, need: m }]), R = { fields: ['list=', 'country=land', 'qualification=name', 'mark=need'], marks: ['percentage=([0-9.]+)%', 'gpa=GPA ([0-9.]+)'], split: ['qualification= / ', 'mark=; '] }
  const ask = async (q, m) => short(await read(list(q, m), R)).map((x) => x[3])
  expect(await ask('First Paper (FP) / Second Paper (SP)', 'FP 60%; SP 70%')).toEqual(['60', '70'])
  expect(await ask('First Paper (FP) / Second Paper (SP)', '60%; 70%')).toEqual(['60', '70'])
  expect(await ask('First Paper (FP) / Second Paper (SP)', 'SP 70%; FP 60%')).toEqual(['ALTERNATIVES_MISORDERED'])
  expect(await ask('First Paper (FP) / Second Paper (SP)', '60%; First Paper 70%')).toEqual(['ALTERNATIVES_MISORDERED'])
  const two = async (a, b) => { const x = await read(JSON.stringify([{ land: 'Aland', name: 'First Paper', need: a }, { land: 'Aland', name: 'First Paper', need: b }]), { ...R, split: [] }); const e = J.entryAnswer(x.result.rows, { shape: 'json_rows', records: R, study_level: 'Bachelor' }, [{ a2: 'AA', a3: 'AAA', name: 'Aland' }]); return [e.answer.rows.length, [...new Set(e.dropped.map((d) => d.reason))].join()] }
  expect(await two('60%', '60%')).toEqual([1, ''])
  expect(await two('60%, GPA 2.9', '60%')).toEqual([0, 'one_mark_with_different_conditions'])
  expect(await two('60%', '65%')).toEqual([0, 'two_marks_for_one_qualification'])
})

test('one answer with many qualifications: a mark line is for the records it names, the rest are set aside and counted; a label opens its own part', async () => {
  const body = JSON.stringify({ rows: [{ q: 'Board paper OR State paper', L1: 'Board - Min 65% of fourState - Min 70% of four', E: '70% in words' }, { q: 'World Paper', L1: 'Total 24 or higher' }, { q: 'Other ways', L1: '60% of something' }] })
  const rules = { fields: ['list=rows', 'qualification=q', 'mark:country=AL;level=one;only=^Board=L1', 'mark:country=any;scale=points;only=^World Paper$=L1'], marks: ['percentage=Min[[:space:]]+([0-9.]+)%', 'points=Total[[:space:]]+([0-9]+)'],
    split: ['mark=(?=State[[:space:]]-)', 'qualification=[[:space:]]OR[[:space:]]'] }
  const a = await read(body, rules)
  expect(a.result.rows.map((r) => [r.country, r.qualification, r.mark, r.printed])).toEqual([['AL', 'Board paper', '65', 'Board - Min 65% of four'], ['AL', 'State paper', '70', 'State - Min 70% of four'], ['any', 'World Paper', '24', 'Total 24 or higher']])
  expect(a.result.counts.set_aside).toBe(1)
  // a row no country is named for is the international qualification's own, when the job knows it; else it is no row
  const quals = [{ code: 'WP', name: 'World Paper', aliases: ['World Paper'] }], m = { shape: 'json_rows', records: rules, study_level: 'Undergraduate' }
  const e = J.entryAnswer(a.result.rows, m, REFS, quals), p = E.entryMatrixParsed(e.answer, e.text, Object.assign([], { forms: [] }), { qualifications: quals })
  expect([p.rows.length, p.qualification_rows.length, p.dropped]).toEqual([2, 1, []])
  expect(J.entryAnswer(a.result.rows, m, REFS).dropped.map((d) => d.reason)).toEqual(['unknown_country'])
})

test('two different marks for one country and qualification are both held; the same mark twice is one row; words the mapping sets aside are named', async () => {
  const of = async (...scores) => J.entryAnswer((await read(JSON.stringify(scores.map((s) => ({ Land: 'Aland', Award: 'Paper', Score: s }))))).result.rows, { ...MAP, skip_text_contains: ['old rule'] }, REFS)
  const two = await of('60%', '65%')
  expect([two.answer.rows.length, two.dropped.map((d) => d.reason), two.completeness.status]).toEqual([0, ['two_marks_for_one_qualification', 'two_marks_for_one_qualification'], 'incomplete'])
  expect((await of('60%', '60 %')).answer.rows).toHaveLength(1)
  const skip = await of('60%', 'old rule: a B or better')
  expect(skip.dropped).toEqual([{ reason: 'no_minimum_published', country: 'Aland', quote: 'Aland | Paper | old rule: a B or better', skip: 'skip_text_contains' }])
  expect(skip.completeness.status).toBe('complete')
})

test('the mapping save accepts the shape in place: checksums before and after, no rule row, no catalogue value; the database proof saves and refuses', () => {
  const f = fs.readdirSync('tests/fixtures/migration-parts/reader_build_20261230').find((x) => x.endsWith('_cf247_s2272_reader_json_rows.sql'))
  const sql = fs.readFileSync(`tests/fixtures/migration-parts/reader_build_20261230/${f}`, 'utf8'), body = sql.replace(/^--.*$/gm, '')
  expect(sql).toMatch(/^-- Replaces: security\.aer_table_mapping_save_v1/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/s2272 pre-flight[\s\S]*execute d;[\s\S]*s2272 read-back/)
  expect(body).toContain("'pdf_rows', 'json_rows') then raise exception")
  expect(body).not.toMatch(/create or replace function|\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|insert into|cron\./i)
  const dbt = fs.readFileSync('supabase/tests/s2272_reader_json_rows.sql', 'utf8')
  for (const s of ['json_rows needs records', 'band ladder as before', 'shape is label_by_level', 'CF-DBTEST-PASSED s2272']) expect(dbt).toContain(s)
})

test('a page that names its own column (releases 445 section 3, 454 section 6): only when every place of study states the same one; never another place\'s column', async () => {
  const R = { fields: ['property=needs', 'list=', 'country=land', 'qualification=name', 'note=how', 'pick=places:column', 'mark=col_{pick}'], marks: ['percentage=([0-9.]+)%'] }
  const needs = JSON.stringify([{ land: 'Aland', name: 'First Paper', col_1: '60%', col_2: '70.5%', how: '<ul><li>best four</li></ul>' }, { land: 'Bland', name: 'Second Paper', col_1: '55 - 60%', col_2: '', how: null }])
  const html = (places, extra = '') => page(`var Page = { run: function () { return 1 }, needs: ${needs}, ${places === null ? '' : `places: ${places},`} ${extra} last: 1 };`)
  const ask = async (places, r = R, extra) => { const a = await read(html(places, extra), r); return a.ok ? a.result.rows.map((x) => x.mark ?? x.reason) : [a.refusal, a.detail] }
  expect(await ask('[{"campus":"X","column":"1"}]')).toEqual(['60', 'MARK_IS_A_RANGE'])
  expect(await ask('[{"campus":"X","column":2},{"campus":"Y","column":"2"}]')).toEqual(['70.5', 'MARK_EMPTY'])
  expect(await ask('[{"campus":"X","column":"1"},{"campus":"Y","column":"2"}]')).toEqual(['AMBIGUOUS', 'places: 2 entries state 2 different columns'])
  for (const none of ['[{"campus":"X","column":"1"},{"campus":"Y"}]', '[{"campus":"X","column":null}]', '[{"campus":"X","column":""}]']) expect(await ask(none), none).toEqual(['NO_MATCH', 'places: an entry states no column'])
  expect((await ask('[]'))[0]).toBe('NO_MATCH')
  expect((await ask(null))[0]).toBe('NO_MATCH')
  expect(await ask('[{"column":"9"}]')).toEqual(['NO_MATCH', 'no record has the column 9'])
  expect((await ask('[{"column":"1 or 2"}]'))[0]).toBe('NO_MATCH')
  expect((await ask('[{"column":"1"}]', R, 'places: [{"column":"2"}],'))[0]).toBe('AMBIGUOUS')
  const a = await read(html('[{"column":"1"},{"column":"1"}]'), R), e = J.entryAnswer(a.result.rows, { shape: 'json_rows', records: R, study_level: 'Bachelor' }, [{ a2: 'AA', a3: 'AAA', name: 'Aland' }, { a2: 'BB', a3: 'BBB', name: 'Bland' }])
  expect(e.answer.rows.map((x) => [x.country_code, x.min_grade, x.conditions.own_column, x.conditions.note])).toEqual([['AA', '60%', { column: '1', stated: 2 }, 'best four']])
  // the settings belong together
  const without = (x) => ({ ...R, fields: R.fields.filter((f) => !f.startsWith(x)) })
  for (const bad of [without('pick='), without('property='), { ...R, fields: R.fields.map((f) => f === 'mark=col_{pick}' ? 'mark=col_1' : f) }, { ...R, fields: R.fields.map((f) => f === 'note=how' ? 'note=how_{pick}' : f) }, { ...R, fields: [...R.fields, 'pick=a:b'] }, { ...R, fields: R.fields.map((f) => f.startsWith('pick=') ? 'pick=places' : f) }])
    expect(await read(html('[{"column":"1"}]'), bad)).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID' })
})

test('a condition is never cut: the quote keeps its width, the whole printed line and the whole note stand beside it; one too long to keep holds the mark', async () => {
  const long = `except ${Array.from({ length: 60 }, (_, i) => `subject ${i}`).join(', ')} and the last one`, R = { fields: ['list=', 'country=land', 'qualification=name', 'note=how', 'mark=need'], marks: ['percentage=([0-9.]+)%'] }
  const one = async (need, how) => { const a = await read(JSON.stringify([{ land: 'Aland', name: 'First Paper', need, how }]), R); return J.entryAnswer(a.result.rows, { shape: 'json_rows', records: R, study_level: 'Bachelor' }, [{ a2: 'AA', a3: 'AAA', name: 'Aland' }]) }
  const x = await one(`60% ${long}`, long), row = x.answer.rows[0]
  expect(row.quote.length).toBeLessThanOrEqual(300)
  expect(row.conditions.line).toBe(`Aland | First Paper | 60% ${long}`)
  expect(row.conditions.note).toBe(long)
  const p = E.entryMatrixParsed(x.answer, x.text, Object.assign([], { forms: [] }), {})
  expect(p.rows).toHaveLength(1)
  expect(p.rows[0].conditions).toMatchObject({ line: row.conditions.line, note: long })
  expect((await one('60%', 'short')).answer.rows[0].conditions).not.toHaveProperty('line')
  const cut = await one('60%', 'x'.repeat(8001))
  expect([cut.answer.rows.length, cut.dropped[0].reason]).toEqual([0, 'condition_too_long'])
})
