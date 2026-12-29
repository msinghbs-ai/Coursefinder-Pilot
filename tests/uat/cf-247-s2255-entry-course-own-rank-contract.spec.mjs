// Guards: CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1): the entry rank a course's own page prints is stored as its band, by rule rows only, held by name when not proven, so the same university's own table answers; both resolvers read a table filed as rank_band as one filed as band_ladder.
// Source contract on the migration (no database). The rolled-back database proof is
// supabase/tests/s2255_entry_course_own_rank.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const dir = 'supabase/migrations/', file = (n) => fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes(n)), 'utf8')
const sql = file('_s2255_'), code = sql.replace(/^--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex')
const bodyOf = (src, fn) => src.match(new RegExp(`function ${fn.replace('.', '\\.')}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const places = [...sql.matchAll(/\('(security\.\w+)\([^']*\)', \$a\$([\s\S]*?)\$a\$, \$b\$([\s\S]*?)\$b\$\)/g)].map((m) => ({ fn: m[1], a: m[2], b: m[3] }))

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
    expect(bodyOf(sql, 'security.admit_now_course_rank_proofs_v1')).toContain(`'${k}'`)
  }
  expect(code).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set_v1/)
  for (const fn of ['security.course_rank_locate_v1', 'security.admit_now_course_rank_proofs_v1', 'security.admit_now_course_rank_v1']) expect(bodyOf(code, fn)).not.toMatch(/\batar\b|selection rank|guaranteed|domestic/i)
  expect(bodyOf(sql, 'security.admit_now_course_rank_proofs_v1')).toContain('RANK_RULES_NOT_SET')
})

test('the row: kind other, no score or grade, the band of the same university\'s own table, one receipt with its reverse; the resolver is read back', () => {
  const w = bodyOf(sql, 'security.admit_now_course_rank_v1')
  expect(w).toContain("select item.course_id, 'other', item.audience, null, item.quote, item.band, item.quote")
  expect(w).not.toMatch(/min_entry_score|min_grade|layer4_review_items/)
  expect(w).toContain('course_entry_row_withdraw_v1')
  expect(w).toContain('arank:READ_BACK')
  const p = bodyOf(sql, 'security.admit_now_course_rank_proofs_v1')
  expect(p).toContain('m.provider_id = r.pid')
  for (const k of ['MANUAL_LOCK', 'COPY_NOT_OPEN', 'LINK_NOT_OWN_HOST', 'ADDRESS_OF_ANOTHER_YEAR', 'IDENTITY_NOT_THIS_COURSE', 'PAGE_TEXT_NOT_READ', 'RANK_NOT_ON_OWN_TABLE', 'BAND_ALREADY_LIVE', 'ANOTHER_BAND_LIVE']) expect(p).toContain(k)
  const l = bodyOf(sql, 'security.course_rank_locate_v1')
  for (const k of ['RANK_NOT_WHOLE', 'RANK_CARRIES_A_MARK', 'RANK_REFUSED_WORDING', 'RANK_OF_ANOTHER_YEAR', 'PAGE_OF_ANOTHER_YEAR', 'PAGE_YEAR_NOT_PRINTED', 'TWO_RANKS_PRINTED', 'NO_RANK_PRINTED']) expect(l).toContain(k)
})

test('nothing dropped or switched on; no consumer function, setting, temporary object or catalogue value; closed to the browser roles', () => {
  expect(code).not.toMatch(/\bdrop\s+|\btruncate\b|\bdelete\s+from\b|create\s+temp|alter\s+table|create\s+table/i)
  expect(code).not.toMatch(/website_v\d_|website_edge_|zoho_|\bapi\.|platform_toolset_settings|\bupdate\s+\w+\./i)
  expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-|\b\d{6}[A-Z]\b|https?:\/\//i)
  for (const m of sql.matchAll(/^create or replace function (security\.\w+)\(/gm)) expect(sql).toMatch(new RegExp(`revoke all on function ${m[1].replace('.', '\\.')}\\([^)]*\\) from public, anon, authenticated;`))
})

test('the rolled-back test compares the resolvers with the definitions before, writes, reads back, holds and reverses', () => {
  const t = fs.readFileSync('supabase/tests/s2255_entry_course_own_rank.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', '(F)', 's2255_before_v3', 'RANK_RULES_NOT_SET', 'BAND_ALREADY_LIVE', 'RANK_NOT_ON_OWN_TABLE', 'course_entry_row_withdraw_v1', 'CF-DBTEST-PASSED s2255']) expect(t).toContain(k)
  expect(t).not.toMatch(/create\s+temp|\b\d{6}[A-Z]\b|\bATAR\b/i)
})
