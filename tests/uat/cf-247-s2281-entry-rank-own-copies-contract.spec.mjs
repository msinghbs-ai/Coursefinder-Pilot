// Guards: CF-247 s2281 EntryRank-OwnCopiesOfCourse (COORD-S1 release 460 §3): a course's entry rank is read from its bound copy and from the newest stored copy filed under it at each other address, every copy passing every check of s2255 on its own; a closed copy, an unsigned copy or two different ranks hold the course; no page is bound
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2281_entry_rank_own_copies.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const dir = 'supabase/migrations/', PARTS = 'tests/fixtures/migration-parts/reader_build_20261230/'
const read = (d, n) => fs.readFileSync(d + fs.readdirSync(d).find((f) => f.includes(n)), 'utf8')
const sql = read(dir, '_s2281_'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, ''), before = read(PARTS, '_s2255_'), live = read(dir, '_reader_build_20261230')
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex')
const bodyOf = (src, fn) => src.match(new RegExp(`function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const flat = (s) => s.replace(/\s+/g, ' ')
const copies = bodyOf(sql, 'course_rank_copies_v1'), one = bodyOf(sql, 'course_rank_copy_outcome_v1'), proofs = bodyOf(sql, 'admit_now_course_rank_proofs_v1')

test('it replaces exactly the text of s2255, drops, schedules and binds nothing, writes no value', () => {
  for (const f of ['admit_now_course_rank_proofs_v1', 'untether_course_entry_rank_requests_v1']) { expect(live).toContain(bodyOf(before, f)); expect(sql).toContain(`'${md5(bodyOf(before, f))}'`) }
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)|\bapi\.|website_v|zoho_v/i)
  expect(code).not.toMatch(/\b(insert\s+into|update)\s+(pipeline|catalogue|ref)\./i)
  expect(code).not.toContain('grant ')
})

test('the copies: the bound one, then the newest open copy of each other address filed under this very course', () => {
  expect(copies).toContain("gg.course_id = p_course and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1")
  expect(copies).toContain('where e.entity_id = p_course and e.storage_path is not null')
  expect(copies).toContain("lower(split_part(e.source_url, '#', 1)) address")
  expect(copies).toContain('distinct on (f.address)')
  expect(copies).toContain('order by f.address, f.captured_at desc nulls last, f.id)')
  expect(copies).toContain("not exists (select 1 from be where")
  // the text and the question are those of s2255, word for word
  const page = bodyOf(before, 'course_rank_page_v1')
  for (const part of [page.slice(page.indexOf("(select r.job_id"), page.indexOf(') t on')), page.slice(page.indexOf('(select jsonb_build_object('), page.indexOf(') q') + 3)]) expect(flat(copies)).toContain(flat(part))
  for (const f of ['untether_course_entry_rank_requests_v1', 'admit_now_course_rank_proofs_v1']) { expect(bodyOf(sql, f)).toContain('security.course_rank_copies_v1('); expect(bodyOf(sql, f)).not.toContain('course_rank_page_v1') }
})

test('a refused or blocked address is left out with every copy of it, and a derived text file is no page', () => {
  expect(copies).toContain("select distinct f.address from f where security.page_refused_v1(p_course, f.source_url) or security.page_refused_v1(p_course, split_part(f.source_url, '#', 1))")
  expect(copies).toContain('not exists (select 1 from n where n.address = f.address)')
  expect(copies).toContain("f.evidence_type is distinct from 'provider_course_page_text'")
  // the refusal is asked of every copy of the address, the derived ones too
  expect(copies.slice(copies.indexOf('f as materialized'), copies.indexOf('n as materialized'))).not.toContain('provider_course_page_text')
})

test('each copy passes every check of s2255 on its own', () => {
  const old = bodyOf(before, 'admit_now_course_rank_proofs_v1'), names = (s) => new Set([...s.matchAll(/'([A-Z][A-Z_]{6,})'/g)].map((m) => m[1]))
  const now = new Set([...names(one), ...names(proofs)])
  for (const n of names(old)) expect(now, n).toContain(n)
  for (const f of ['provider_page_host_v1', 'd74_domestic_course_url_v2', 'course_identity_v2', 'page_audience_outcome_v1', "'international_view'", 'untether_course_entry_rank_shape_v1', 'a.reader_build = p_build', "a.copy_digest = v_ref ->> 'copy'"]) expect(one).toContain(f)
  // from the table to the live and withdrawn rows nothing moved
  const tail = (s) => s.slice(s.indexOf("if coalesce(cardinality(v_bands), 0) <> 1"), s.indexOf('course_id := r.rid;'))
  expect(tail(proofs)).toBe(tail(old))
})

test('what holds the course, whichever copy prints the rank', () => {
  for (const n of ["reason := 'NO_SIGNED_READING'; stands := 'holds'", "reason := 'SIGNED_READING_NOT_ON_COPY'; stands := 'holds'", "'unread')); stands := 'holds'"]) expect(one).toContain(n)
  expect(one).toContain("case when v_hold = 'NO_RANK_PRINTED' or v_hold = 'PAGE_YEAR_NOT_PRINTED' then 'silent' else 'holds' end")
  expect(one.indexOf('page_audience_outcome_v1')).toBeGreaterThan(one.indexOf("'IDENTITY_NOT_THIS_COURSE'"))  // only this course's own page can close it
  expect(proofs).toContain("then 'RANK_DIFFERS_BETWEEN_COPIES' end")
  expect(proofs).toContain("if z.is_bound and z.stands = 'silent' and z.loc is null and z.reason <> 'INTERNATIONAL_VIEW_NOT_PROVED' then pg := z; exit; end if;")
  expect(proofs).toContain('order by k.is_bound desc, k.captured_at desc nulls last, k.evidence_id')
})

test('the writer names the copy it stands on, in the row and in the receipt; the live test compares with the definition before', () => {
  expect(bodyOf(before, 'admit_now_course_rank_v1').split("'basis', 'bound_copy'")).toHaveLength(3)
  expect(sql).toContain("coalesce(item.detail->>'basis', 'bound_copy')")
  const t = fs.readFileSync('supabase/tests/s2281_entry_rank_own_copies.sql', 'utf8')
  expect(bodyOf(t, 's2281_before_proofs_v1')).toBe(bodyOf(before, 'admit_now_course_rank_proofs_v1'))
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', 'RANK_DIFFERS_BETWEEN_COPIES', 'RANK_WITHDRAWN_BEFORE', 'a page was bound or rebound', 'CF-DBTEST-PASSED s2281']) expect(t).toContain(k)
})
