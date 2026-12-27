// Guards: CF-247 s2207 FeeSchedule-RepeatedHeading (COORD-S1 release 261 §1, release 274 §2, release 288 §3 (i) page furniture and (ii) the companion the reader checked, release 292 §1 a table opener is never furniture and release 293 §5 a changing number is furniture only where proved the page number; name approved by COORD-S1 under the Platform Admin's 26 Dec 2026 item 2 delegation): in fee-schedule-etl a fee table's heading printed again word for word carries the same table on only when every line between the prints is a data line naming no other audience or year; any other text between them refuses the read as before; each listed code is counted across the joined blocks (printed twice, it is held). The container's C1 operation still reads repeated headings the old way until the reader cutover (release 247 §3). No university value in code (RULE 0 §5 and §7). QA's cases are in cf-247-ondemand-fee-repeated-heading.spec.mjs.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'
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
  expect(e).toContain('if (!rows.slice(hits[k] + width, hits[k + 1]).every((line) => (isData(line) || furniture(line)) && !bad(line))) return null;')
  expect(e).toContain('furniture: Furniture = () => false')  // release 288 section 3 (i): no furniture, the join as before
  expect(e).toContain('if (gap.slice(0, firstData < 0 ? gap.length : firstData).some(pageNumber)) return null;')  // release 293 section 5: header zone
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

// COORD-S1 release 286 section 2: the database's year-context test in svc_fee_schedule_apply_verified_v1 reads an underscore as a word separator, as
// fee-schedule-etl does (release 271 section 4), so a heading the reader accepts ("Fees_<year>") is not refused as D-4. No heading text in code.
test('svc_fee_schedule_apply_verified_v1: an underscore separates words in the year-context test (migration 20261217228050), the stored context unchanged', () => {
  const sql = fs.readFileSync('supabase/migrations/20261217228050_cf247_s2205_fee_schedule_publish_order_part5.sql', 'utf8')
  const body = sql.replace(/^--.*$/gm, '')
  const us = body.slice(body.indexOf('do $us$'), body.indexOf('end $us$;'))
  expect(us).toContain("o text := $o$    or not (p_year_context ~* '\\minternational\\M' and p_year_context ~* '\\m(tuition|fees?)\\M'")
  expect(us).toContain("n text := $n$    or not (replace(p_year_context,'_',' ') ~* '\\minternational\\M' and replace(p_year_context,'_',' ') ~* '\\m(tuition|fees?)\\M'")
  expect(us).toContain("and replace(p_year_context,'_',' ') ~ ('\\m'||p_fee_year||'\\M'))$n$;")
  expect(us).toContain("if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception")
  expect(us).toContain('execute replace(d, o, n);')
  expect(body).toContain("position('w.year_context=p_year_context' in a) = 0")  // the stored year context and its comparison are unchanged
  expect(EDGE).toContain('const candidate = displayed.split("_").join(" ");')  // the reader's own reading, which the database now matches
  expect(fs.readFileSync('supabase/tests/s2205_fee_schedule_publish_order.sql', 'utf8')).toContain('s2205 (U)')
})

// COORD-S1 release 288 section 3 (i): page furniture. A non-data line recurring on every page of the same PDF (provider name, provider code line,
// "page n of m", digits read as one shape) is skipped between two prints of one heading; found by recurrence only, never by a word in code.
function section(start, end) {
  const i = EDGE.indexOf(start), j = EDGE.indexOf(end, i)
  if (i < 0 || j <= i) throw new Error('Cannot locate fee reader section ' + start)
  return EDGE.slice(i, j).replace(/export function/g, 'function')
}
const R = new Function(transformSync(
  section('export function documentAudienceLine', '// PR-B B1 (CF-247, COORD-20261209-020): the English language tables') +
  section('const CODE_CELL', 'const j = (b: unknown'), { loader: 'ts' }
).code + '\nreturn { retainedScheduleYearContext, schedulePeriodRx, scheduleTableScope, tableBlockProvenance, parseRows, scheduleRules, pageFurniture, opensTable, SCOPE_DATA }')()
const other = [/\bdomestic\b/i]
const rules = { cells: [/^\$\d{1,3}(,\d{3})+$/], range: [1000, 100000], exclude: [] }
const foot = (n) => ['Example Institute of Learning', 'Provider Code 00000X', `Example list Page ${n} of 2`]
function readPages(pages) {
  const lines = pages.flatMap((p) => p.rows)
  const furniture = R.pageFurniture(pages, (l) => R.SCOPE_DATA.test(l), R.opensTable(R.schedulePeriodRx(sc.fee_period)))  // as the reader calls it
  const context = R.retainedScheduleYearContext(lines, sc, [], other)
  const scope = R.scheduleTableScope(lines, context, sc, other, R.schedulePeriodRx(sc.fee_period), furniture)
  const rows = scope.hold ? [] : R.scheduleRules(R.parseRows(scope.rows, rules), sc).rows.filter((r) => sc.codes.includes(r.course_cricos) && !scope.excluded.includes(r.course_cricos))
  const proof = R.tableBlockProvenance(lines, context, rows.map((r) => r.raw), sc.fee_year, other, furniture)
  const plain = R.scheduleTableScope(lines, context, sc, other, R.schedulePeriodRx(sc.fee_period))  // no furniture: exactly as before
  return { scope, proof, plain, rows: rows.map((r) => [r.course_cricos, r.amount]) }
}

test('release 288 §3 (i): a footer between two prints of one heading is page furniture and the table joins; without pages it refuses as before', () => {
  const { scope, proof, plain, rows } = readPages([{ rows: [heading, a, ...foot(1)] }, { rows: [heading, b, ...foot(2)] }])
  expect(scope.hold).toBeNull()
  expect(rows).toEqual([['012345A', 13000], ['067890B', 14000]])
  expect(proof).toMatchObject({ ok: true, table: heading })
  expect(plain.hold).toBe('heading_not_unique')
  // one page only: nothing is furniture
  const one = R.pageFurniture([{ rows: [heading, a, ...foot(1), heading, b] }], (l) => R.SCOPE_DATA.test(l))
  expect(one(foot(1)[0])).toBe(false)
})

test('release 288 §3 (i): a line printed on one page only, or furniture naming another audience or year, still refuses the join', () => {
  const once = readPages([{ rows: [heading, a, ...foot(1), 'Notes for this page only'] }, { rows: [heading, b, ...foot(2)] }])
  expect(once.scope.hold).toBe('heading_not_unique')
  for (const f of ['Domestic students office', 'Updated 2026']) {
    const r = readPages([{ rows: [heading, a, f, ...foot(1)] }, { rows: [heading, b, f, ...foot(2)] }])
    expect(r.scope.hold, f).toBe('heading_not_unique')
  }
})

test('release 288 §3 (i): a data row repeated on every page is never furniture and still counts as a row', () => {
  const pages = [{ rows: [heading, a, ...foot(1)] }, { rows: [heading, a, b, ...foot(2)] }]
  const furniture = R.pageFurniture(pages, (l) => R.SCOPE_DATA.test(l))
  expect(furniture(a)).toBe(false)
  expect(furniture(foot(1)[2])).toBe(true)  // "Page 1 of 2" and "Page 2 of 2" are one shape
  const { scope, rows } = readPages(pages)
  expect(scope.hold).toBeNull()
  expect(scope.excluded).toContain('012345A')  // printed twice across the joined blocks: held
  expect(rows).toEqual([['067890B', 14000]])
  expect(fnBody(EDGE, 'pageFurniture')).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/|domestic|international|cricos|footer/i)
  expect(EDGE).toContain('const furniture = headingRows === pageRows && d.pages.length > 1 ? pageFurniture(d.pages, (l) => SCOPE_DATA.test(l), opensTable(schedulePeriodRx(sc.fee_period || "year", readRules.periodPatterns || {}))) : undefined;  // release 292 section 1')
})

// COORD-S1 release 292 section 1 and release 293 section 5 (S1-Acceptance 12:34): recurrence never overrides a table boundary. A line that opens another
// table (a numbered table caption, a period heading) is never furniture; a number that changes from page to page is furniture only where it is proved to
// be the page number (equal to the page's own number, after the page's last data line). Invented captions; no word added to code.
test('release 292 §1: two numbered tables, or two period headings, under one heading on every page refuse (heading_not_unique)', () => {
  for (const cap of [(n) => `Table ${n}`, (n) => `Group ${n} fees per semester`]) {
    const r = readPages([{ rows: [heading, cap(1), a, ...foot(1)] }, { rows: [heading, cap(2), b, ...foot(2)] }])
    expect(r.scope.hold, cap(1)).toBe('heading_not_unique')
    expect(r.proof.ok, cap(1)).toBe(false)
    expect(r.rows).toEqual([])
  }
  const opens = R.opensTable(R.schedulePeriodRx('semester'))
  for (const line of ['Table 3', 'Group 2 fees per semester', 'Fees per year', 'Annual tuition']) expect(opens(line), line).toBe(true)
  for (const line of foot(1)) expect(opens(line), line).toBe(false)
})

test('release 293 §5: "Section n" captions are not page numbers, before or after the heading, and never join two tables', () => {
  // caption under the heading: the two prints cannot join
  const under = [{ rows: [heading, 'Section 1', a, ...foot(1)] }, { rows: [heading, 'Section 2', b, ...foot(2)] }]
  const r = readPages(under)
  expect(r.scope.hold).toBe('heading_not_unique')
  expect(r.proof.ok).toBe(false)
  // caption above the heading: "Section 1" plus the heading is printed once, so only that table is read; the second table's code is never taken
  const above = [{ rows: ['Section 1', heading, a, ...foot(1)] }, { rows: ['Section 2', heading, b, ...foot(2)] }]
  const q = readPages(above)
  expect(q.rows).toEqual([['012345A', 13000]])
  expect(q.scope.excluded).toContain('067890B')
  // 'Section n' on page n looks like a page number, so the join's header zone refuses it (release 293 section 5)
  expect(R.pageFurniture(under, (l) => R.SCOPE_DATA.test(l)).pageNumber('Section 2')).toBe(true)
})

test('release 293 §5: a page number (footer, or a header above the heading as in a two-page research list) joins only where it equals the page number', () => {
  const ok = readPages([{ page: 1, rows: [heading, a, 'Example Institute of Learning', '1'] }, { page: 2, rows: [heading, b, 'Example Institute of Learning', '2'] }])
  expect(ok.scope.hold).toBeNull()
  expect(ok.rows).toEqual([['012345A', 13000], ['067890B', 14000]])
  expect(ok.proof).toMatchObject({ ok: true, table: heading })
  // the page-number line printed at the top of each page, above the heading (provider name, provider code, "(ARBN …) … Page n of 2")
  // (the heading's period is printed in its column header, as research lists print "(per annum)")
  const top = (n) => ['Example Institute of Learning', 'Provider Code 00000X', `(ARBN 000 000 000) example.edu/list Page ${n} of 2`]
  const cols = ['Example research international 2027 tuition fees', 'Course name | Course | Tuition fee', 'Code | (per semester)']
  const head = readPages([{ page: 1, rows: [...top(1), ...cols, a] }, { page: 2, rows: [...top(2), ...cols, b] }])
  expect(head.scope.hold).toBeNull()
  expect(head.rows).toEqual([['012345A', 13000], ['067890B', 14000]])
  expect(head.proof).toMatchObject({ ok: true, table: cols.join('\n') })
  // a footer number that is not the page's own (off by one) is not furniture
  const off = readPages([{ page: 1, rows: [heading, a, ...foot(2)] }, { page: 2, rows: [heading, b, 'Example Institute of Learning', 'Provider Code 00000X', 'Example list Page 3 of 2'] }])
  expect(off.scope.hold).toBe('heading_not_unique')
  // the next caption printed at the foot of the page before it starts (its number is the next page's): not furniture
  const next = readPages([{ page: 1, rows: [heading, a, 'Section 2'] }, { page: 2, rows: [heading, b, 'Section 3'] }])
  expect(next.scope.hold).toBe('heading_not_unique')
  // a caption numbered like its page, printed under the heading: a page number in the header zone is never joined
  const zone = readPages([{ page: 1, rows: [heading, 'Part 1', a] }, { page: 2, rows: [heading, 'Part 2', b] }])
  expect(zone.scope.hold).toBe('heading_not_unique')
  expect(zone.proof.ok).toBe(false)
  // digits the same on every page (a provider code) are furniture as before, wherever they sit
  const fixedDigits = R.pageFurniture([{ rows: ['Provider Code 00000X', heading, a] }, { rows: ['Provider Code 00000X', heading, b] }], (l) => R.SCOPE_DATA.test(l))
  expect(fixedDigits('Provider Code 00000X')).toBe(true)
  expect(fixedDigits.pageNumber('Provider Code 00000X')).toBe(false)
  expect(fnBody(EDGE, 'pageFurniture')).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/|domestic|international|cricos|footer"|section|table|part/i)
  expect(fnBody(EDGE, 'opensTable')).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/|domestic|international|section/i)
})

// COORD-S1 release 288 section 3 (ii): the apply cites the companion copy the reader checked (id and hash on every verified row), never a fresh lookup
test('release 288 §3 (ii): verified rows carry the checked companion, and the apply cites it (migration 20261217228060)', () => {
  expect(EDGE).toContain('.map((x) => companionLine && companion?.outcome === "proved_audience" ? { ...x, companion_evidence_id: companion.evidence_id, companion_sha256: companion.sha256 ?? null } : x)')
  expect(EDGE).toContain('...(outcome === "proved_audience" ? { sha256: String(comp.content_hash || "") } : {})')
  const sql = fs.readFileSync('supabase/migrations/20261217228060_cf247_s2208_fee_schedule_companion_from_reading.sql', 'utf8')
  expect(sql).toContain("'41171f1aa3fd206de2f7438c9684c20e'")
  expect(sql).toContain("into v_companion from pipeline.evidence_artifacts e where e.id = v_comp_id::uuid and e.valid_to is null;")
  for (const reason of ['AUDIENCE_COMPANION_NOT_FROM_READING', 'AUDIENCE_COMPANION_CHANGED_SINCE_READ', 'AUDIENCE_COMPANION_COPY_CHANGED']) expect(sql).toContain(reason)
  expect(sql).toContain("position('e.id = (reg.audience_companion->>''evidence_id'')::uuid' in a) > 0 then raise exception")
  expect(sql).toContain("'1c92e4add6b3bc266114261881856a20'")  // the validator is unchanged
  expect(sql.replace(/^--.*$/gm, '')).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/|\b20[0-9]{2}\b/)
  expect(fs.readFileSync('supabase/tests/s2208_fee_schedule_companion_from_reading.sql', 'utf8')).toContain('CF-DBTEST-PASSED s2208 companion from reading')
})
