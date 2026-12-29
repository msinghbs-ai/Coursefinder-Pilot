// Guards: CF-247 s2291 EntryClause-SameChecksAsRank (COORD-S1 release 467 §4 (a)): the entry clause is taken only from copies that pass the checks of the rank route: not a domestic view, not closed to international students, not refused; two proven copies with different clauses hold the course; the writer refuses by itself
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2291_entry_clause_same_checks.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/', PARTS = 'tests/fixtures/migration-parts/reader_build_20261230/'
const read = (d, n) => fs.readFileSync(d + fs.readdirSync(d).find((f) => f.includes(n)), 'utf8')
const sql = read(dir, '_s2291_'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, ''), rank = read(dir, '_s2281_')
const bodyOf = (src, fn) => src.match(new RegExp(`function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const copies = bodyOf(sql, 'entry_clause_copies_v1'), one = bodyOf(sql, 'entry_clause_copy_outcome_v1'), proofs = bodyOf(sql, 'admit_now_entry_clause_proofs_v1'), t = fs.readFileSync('supabase/tests/s2291_entry_clause_same_checks.sql', 'utf8')

test('it replaces exactly the live text, drops, schedules, binds and writes nothing', () => {
  for (const m of ['d0d05037f19163bf1e3fd36681aaac98', 'dbee42b9c950b533a09e102dc5c45b1b', 'f32e524c07bf0b067875cfe485d3e81d']) expect(sql).toContain(m)
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)|\bapi\.|website_v|zoho_v|\bgrant\b/i)
  expect(code).not.toMatch(/\b(insert\s+into|update)\s+(pipeline|catalogue|ref)\./i)
})

test('the copies are those of the rank route, so a refused address and a derived file are left out there', () => {
  expect(copies).toContain('from security.course_rank_copies_v1(p_provider, p_course, null) z')
  expect(copies).toContain("r.output ->> 'text' = z.printed")
  for (const f of ['untether_entry_clause_requests_v1', 'admit_now_entry_clause_proofs_v1']) expect(bodyOf(sql, f)).toContain('security.entry_clause_copies_v1(')
})

test('every copy is asked whether it is a domestic view and whether it closes the course; only this course\'s own page can close it', () => {
  for (const f of ['security.d74_domestic_course_url_v2(p_provider, v_url)', 'security.page_audience_outcome_v1(p_provider, v_ev)', 'security.provider_page_host_v1(p_provider, v_url)', 'security.course_identity_v2(p_provider, v_ev)', 'a.reader_build = p_build']) expect(one).toContain(f)
  expect(one.indexOf('page_audience_outcome_v1')).toBeGreaterThan(one.indexOf("'IDENTITY_NOT_THIS_COURSE'"))
  expect(one).toContain("'unread')); stands := 'holds'")
  expect(one).toContain("if not v_bound and (select x.output->'international_view'")
  // the audience check is the rank route's own line
  const line = (s) => s.split('\n').find((l) => l.includes("reason := 'AUDIENCE_'")).trim()
  expect(line(one)).toBe(line(bodyOf(rank, 'course_rank_copy_outcome_v1')))
})

test('the course: the page of record first; a hold before a proof; different clauses hold', () => {
  expect(proofs).toContain('order by k.is_bound desc, k.captured_at desc nulls last, k.evidence_id')
  expect(proofs).toContain("if z.is_bound and z.stands = 'silent' and z.loc is null then exit; end if;")
  expect(proofs).toContain("then 'CLAUSE_DIFFERS_BETWEEN_COPIES' else 'ROW_VERIFIED' end")
  for (const n of ['COURSE_UNKNOWN', 'COURSE_NOT_ACTIVE', 'ENTRY_ALREADY_LIVE', 'MANUAL_LOCK', 'LAYER4_PENDING', 'NO_BOUND_PAGE']) expect(proofs).toContain(`'${n}'`)
  for (const n of ['RETAINED_HASH_MISMATCH', 'LINK_NOT_OWN_HOST', 'PAGE_TEXT_NOT_READ', 'FEE_LINE_RULE_NOT_SET', 'NO_ENTRY_SECTION_RULE', 'FOOTNOTE_RULE_NOT_SET', 'NO_SIGNED_READING', 'SIGNED_READING_NOT_ON_COPY']) expect(one).toContain(`'${n}'`)
})

test('the writer refuses by itself, before it reads the clause; the live test proves both', () => {
  const edit = sql.slice(sql.indexOf('do $edit$'), sql.indexOf('end $edit$'))
  for (const k of ["'held', 'DOMESTIC_VIEW_SELECTED'", "'held', 'PAGE_REFUSED'", "'held', 'AUDIENCE_NOT_OFFERED'", 'is not found exactly once']) expect(edit).toContain(k)
  for (const k of ['(A)', '(B)', '(C)', '(D)', 'the writer called directly takes it', 'CLAUSE_DIFFERS_BETWEEN_COPIES', 'a page was bound or rebound', 'CF-DBTEST-PASSED s2291']) expect(t).toContain(k)
})
