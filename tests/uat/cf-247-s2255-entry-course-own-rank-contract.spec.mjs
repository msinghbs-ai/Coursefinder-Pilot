// Guards: CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1): the entry rank a course's own page prints is read by the reader container (operation course_entry_rank) and stored as its band, by rule rows only, held by name when not proven, so the same university's own table answers; both resolvers read a table filed as rank_band as one filed as band_ladder.
// Source contract on the migration (no database) and the operation itself, run as the container runs it, on invented pages. The rolled-back database proof is
// supabase/tests/s2255_entry_course_own_rank.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const dir = 'supabase/migrations/', PARTS = 'tests/fixtures/migration-parts/reader_build_20261230/', file = (n) => { const d = fs.readdirSync(PARTS).some((f) => f.includes(n)) ? PARTS : dir; return fs.readFileSync(d + fs.readdirSync(d).find((f) => f.includes(n)), 'utf8') }
const sql = file('_s2255_'), code = sql.replace(/^--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex')
const bodyOf = (src, fn) => src.match(new RegExp(`function ${fn.replace('.', '\\.')}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const places = [...sql.slice(sql.indexOf('do $edit$'), sql.indexOf('end $edit$')).matchAll(/\('(security\.\w+)\([^']*\)', \$a\$([\s\S]*?)\$a\$, \$b\$([\s\S]*?)\$b\$\)/g)].map((m) => ({ fn: m[1], a: m[2], b: m[3] }))

test('the resolvers: the live definition with one place replaced, a table filed as rank_band read as a band ladder', () => {
  const v1 = bodyOf(fs.readFileSync('tests/fixtures/untether-acceptance/live/security.entry_resolve_v1.sql', 'utf8'), 'security.entry_resolve_v1')
  const v3 = bodyOf(file('_s1968_engine_aer53'), 'security.entry_resolve_v3')
  expect(places).toHaveLength(4)
  for (const [i, live] of [v1, v3].entries()) {
    expect(sql).toContain(md5(live))
    expect(live.split(places[i].a)).toHaveLength(2)
    expect(sql.slice(sql.indexOf('$post$'))).toContain(md5(live.replace(places[i].a, () => places[i].b)))
    expect(places[i].b).toBe(places[i].a.replace("= 'band_ladder'", "in ('band_ladder', 'rank_band')"))
  }
})

test('the clause writer: only the stored rank row is left out of its live-row checks', () => {
  for (const p of places.slice(2)) expect(p.b).toContain("q.provenance->>'contract' is distinct from 's2255'")
  expect(places[2].b.startsWith(places[2].a)).toBe(true)
  expect(sql).toContain('is not found exactly once')
})

test('the wording, the refusals, the audience and the page year are rule rows; no value is set and none is written in code', () => {
  for (const k of ['course_rank_patterns', 'course_rank_refuse_patterns', 'course_rank_year_patterns', 'course_rank_audience']) {
    expect(sql).toContain(`('aer', '${k}'`)
    expect(bodyOf(sql, 'security.untether_course_entry_rank_keys_v1')).toContain(`'${k}'`)
  }
  expect(code).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set_v1/)
  for (const m of code.matchAll(/^create or replace function (security\.\w+)\(/gm)) expect(bodyOf(code, m[1]).replace(/d74_domestic_course_url_v2|DOMESTIC_VIEW_SELECTED/g, ''), m[1]).not.toMatch(/\batar\b|selection rank|guaranteed|domestic/i)
  expect(bodyOf(sql, 'security.admit_now_course_rank_proofs_v1')).toContain('RANK_RULES_NOT_SET')
})

test('the row: kind other, no score or grade, the band of the same university\'s own table, one receipt with its reverse; the resolver is read back', () => {
  const w = bodyOf(sql, 'security.admit_now_course_rank_v1')
  expect(w).toContain("select item.course_id, 'other', item.audience, null, item.quote, item.band, item.quote")
  expect(w.slice(w.indexOf('insert into catalogue.course_entry_requirements'), w.indexOf('returning to_jsonb(x) into v_row'))).not.toMatch(/min_entry_score|min_grade/)
  expect(w).not.toMatch(/layer4_review_items/)
  expect(w).toContain('course_entry_row_withdraw_v1')
  // no answer, an error or another answer of either feed undoes the row and its receipt: the read-back stands inside the write's own block, before ADMITTED
  const back = w.slice(w.indexOf('returning id into v_event'), w.indexOf("v_disp := 'ADMITTED'"))
  for (const k of ['arank:NOT_ANSWERED_FROM_TABLE', 'arank:FEED_NO_ANSWER', 'arank:FEED_ANSWERS_OTHERWISE']) expect(back).toContain(k)
  expect(w).not.toContain('not_in_feed')
  expect(w.indexOf("v_disp := 'ADMITTED'")).toBeLessThan(w.indexOf('exception when others then\n        get stacked diagnostics'))
  const p = bodyOf(sql, 'security.admit_now_course_rank_proofs_v1')
  expect(p).toContain('security.course_rank_table_v1(r.id)')
  // the page is the international student's: no domestic view, the international view proved on the copy's own bytes, no wording that closes the course to them
  for (const k of ['security.d74_domestic_course_url_v2(r.pid, pg.source_url)', "x.output->'international_view'", 'INTERNATIONAL_VIEW_NOT_PROVED', 'security.page_audience_outcome_v1(r.pid, pg.evidence_id)']) expect(p).toContain(k)
  expect(bodyOf(sql, 'security.course_rank_table_v1')).toContain('t.provider_id = c.provider_id')
  for (const k of ['MANUAL_LOCK', 'COPY_NOT_OPEN', 'LINK_NOT_OWN_HOST', 'ADDRESS_OF_ANOTHER_YEAR', 'IDENTITY_NOT_THIS_COURSE', 'PAGE_TEXT_NOT_READ', 'RANK_NOT_ON_OWN_TABLE', 'BAND_ALREADY_LIVE', 'ANOTHER_BAND_LIVE', 'RANK_WITHDRAWN_BEFORE']) expect(p).toContain(k)
  // a withdrawn rank never comes back by itself, every check is made again behind the lock, and both feeds are read back for every country of the table
  expect(p).toMatch(/q\.status <> 'active' and q\.provenance->>'contract' = 's2255' and q\.benchmark_band = v_bands\[1\]/)
  expect(p).toContain("m.entity = 'provider' and m.entity_id = r.pid")
  expect(w.indexOf('pg_advisory_xact_lock')).toBeLessThan(w.indexOf('if again is distinct from item'))
  expect(w.indexOf('if again is distinct from item')).toBeLessThan(w.indexOf('insert into catalogue.course_entry_requirements'))
  for (const k of ['public.website_v3_course(c.stable_key, v_cc)', 'public.zoho_v3_course(c.stable_key, v_cc)', 'NOT_REACHED']) expect(w).toContain(k)
  for (const k of ['NO_SIGNED_READING', 'SIGNED_READING_NOT_ON_COPY', 'PAGE_OF_ANOTHER_YEAR', 'RANK_OF_ANOTHER_YEAR']) expect(p).toContain(k)
})

test('the database reads no page: the page text is only handed to the container, digested, and cut at the signed place', () => {
  for (const fn of ['security.admit_now_course_rank_proofs_v1', 'security.admit_now_course_rank_v1', 'security.course_rank_page_v1', 'security.untether_course_entry_rank_shape_v1', 'security.untether_course_entry_rank_requests_v1']) {
    for (const m of bodyOf(sql, fn).matchAll(/[^\n]*\bprinted\b[^\n]*/g)) expect(m[0], fn).not.toMatch(/regexp_|~\*?|\blike\b|strpos|split_part|position\(/i)
  }
  expect(bodyOf(sql, 'security.admit_now_course_rank_proofs_v1')).toContain("substr(pg.printed, (v_loc->>'start')::int, (v_loc->>'length')::int) is distinct from v_loc->>'quote'")
  expect(sql).not.toContain('course_rank_locate')
  expect(bodyOf(sql, 'security.admit_now_course_rank_proofs_v1')).toContain('a.reader_build = v_build')
})

const P = 'rank of ([0-9]{1,2}(?:\\.[0-9]{1,2})?)', R = 'past offers'
async function read(text, extra = {}, input = {}) {
  const { ops, contract } = await loadOps()
  const keys = { 'aer.course_rank_patterns': [P], 'aer.course_rank_refuse_patterns': [R], 'aer.course_rank_audience': ['all'], ...extra }
  for (const k of Object.keys(keys)) if (keys[k] === undefined) delete keys[k]
  const rules = { field: 'aer', keys }
  return ops.runOp({ job_id: 'j', item_id: 'i', op: 'course_entry_rank', op_version: 1, evidence: { evidence_id: 'e', sha256: await contract.sha256Hex(text), content_type: 'text/plain', text }, rules,
    rule_digest: await contract.ruleDigest(rules), input: { course: 'c', width: 300, ...input } }, { build: 'b', maxBytes: 1e6, maxPages: 1 })
}
test('the operation: one whole rank with its span, counted in characters; every hold by its name', async () => {
  const text = 'Entry 𝟙 needs a rank of 80.5, or equal.', a = await read(text)
  expect(a.ok).toBe(true); expect(a.unbacked_values).toEqual([])
  expect(a.result).toMatchObject({ hold: null, rank: '80.5', audience: 'all', places: 1, page_years: [], near_years: [], span: 'rank' })
  expect([...text].slice(a.spans[0].start, a.spans[0].end).join('')).toBe('rank of 80.5'); expect(a.spans[0].text).toBe('rank of 80.5')
  const hold = async (t, extra) => (await read(t, extra)).result.hold
  for (const [t, want] of [['a rank of 80* or so', 'RANK_CARRIES_A_MARK'], ['a rank of 80 †', 'RANK_CARRIES_A_MARK'], ['a rank of 80%', 'RANK_CARRIES_A_MARK'], ['a rank of 80+', 'RANK_CARRIES_A_MARK'],
    ['a rank of 800', 'RANK_NOT_WHOLE'], ['a rank of 80 and a rank of 85', 'TWO_RANKS_PRINTED'], ['a rank of 80 (past offers)', 'RANK_REFUSED_WORDING'], ['Past offers for applicants who are citizens: a rank of 80', 'RANK_REFUSED_WORDING'], ['no words', 'NO_RANK_PRINTED'],
    ['a rank of 80 and a rank of 80.0', null]]) expect(await hold(t), t).toBe(want)
  const Y = { 'aer.course_rank_year_patterns': ['Year ([0-9]{4})'] }
  expect(await hold('a rank of 80', Y)).toBe('PAGE_YEAR_NOT_PRINTED')
  expect((await read('Year 2031. In 2030 a rank of 80', Y)).result).toMatchObject({ page_years: [2031], near_years: [2030, 2031] })
})
test('the operation refuses a missing key, a pattern it cannot read exactly, another field and the page itself', async () => {
  expect(await read('a rank of 80', { 'aer.course_rank_refuse_patterns': undefined })).toMatchObject({ ok: false, refusal: 'RULE_KEY_MISSING' })
  expect(await read('a rank of 80', { 'aer.course_rank_refuse_patterns': [] })).toMatchObject({ ok: false, refusal: 'RULE_KEY_MISSING' })
  expect(await read('a rank of 80', { 'aer.course_rank_patterns': ['(?x)rank ([0-9]{2})'] })).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID' })
  expect(await read('a rank of 80', {}, { width: 0 })).toMatchObject({ ok: false, refusal: 'REQUEST_IDENTITY_MISSING' })
  const src = fs.readFileSync('cloudflare/reader-burst/container/ops/op-course-entry-rank.ts', 'utf8').replace(/\/\/.*$/gm, '')
  expect(src).not.toMatch(/\batar\b|selection rank|guaranteed|domestic|fetch\(/i)
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toContain('container/ops/op-course-entry-rank.ts')
})

test('nothing dropped or switched on; no consumer function, setting, temporary object or catalogue value; closed to the browser roles', () => {
  expect(code).not.toMatch(/\bdrop\s+|\btruncate\b|\bdelete\s+from\b|create\s+temp|alter\s+table|create\s+table/i)
  expect(code).not.toMatch(/website_v2|website_v\d_(?!course\()|website_edge_|zoho_v2|function public\.|\bapi\.|platform_toolset_settings|\bupdate\s+\w+\./i)
  expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-|\b\d{6}[A-Z]\b|https?:\/\//i)
  for (const m of sql.matchAll(/^create or replace function (security\.\w+)\(/gm)) expect(sql).toMatch(new RegExp(`revoke all on function ${m[1].replace('.', '\\.')}\\([^)]*\\) from public, anon, authenticated;`))
})

test('the rolled-back test compares the resolvers with the definitions before, writes, reads back, holds and reverses', () => {
  const t = fs.readFileSync('supabase/tests/s2255_entry_course_own_rank.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', '(F)', 's2255_before_v3', 'RANK_RULES_NOT_SET', 'NO_SIGNED_READING', 'SIGNED_READING_NOT_ON_COPY', 'svc_untether_op_answer_store_v1', 'RANK_WITHDRAWN_BEFORE', 'course_entry_row_restore_v1', 'FEED_NO_ANSWER', 'DOMESTIC_VIEW_SELECTED', 'AUDIENCE_NOT_OFFERED', 'BAND_ALREADY_LIVE', 'RANK_NOT_ON_OWN_TABLE', 'course_entry_row_withdraw_v1', 'CF-DBTEST-PASSED s2255']) expect(t).toContain(k)
  expect(t).not.toMatch(/create\s+temp|\b\d{6}[A-Z]\b|\bATAR\b/i)
})
