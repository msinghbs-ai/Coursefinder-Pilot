// Guards: v7.2 G3 approved speed change (Platform Admin 9 Dec 2026 19:47 AEDT, chat, relayed by COORD; Decision 266 approval line): public.website_v2_course(text) and (text,text) find a course by a union of three indexed lookups with the same match, count, choice, signatures, shapes and errors; the edge functions are unchanged and the baseline is re-taken in the approved migration.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261216231000_cf247_g3_identifier_lookup_speed.sql', 'utf8')
const UNION = ["select d.course_id from search.course_documents d where lower(d.course_stable_key)=lower(btrim(p_identifier))",
  "union select d.course_id from search.course_documents d where lower(d.course_code)=lower(btrim(p_identifier))",
  "union select i.course_id from catalogue.course_identifiers i join search.course_documents d on d.course_id = i.course_id",
  "where i.scheme = 'studysearch' and upper(i.identifier) = upper(btrim(p_identifier))"]
const news = [...M.matchAll(/\$n\$([\s\S]*?)\$n\$/g)].map((m) => m[1])
const olds = [...M.matchAll(/\$o\$([\s\S]*?)\$o\$/g)].map((m) => m[1])

test('the approval line and the reason are recorded; the baseline is re-taken in the migration', () => {
  expect(M.split('\n')[0]).toBe('-- Consumer API change approved: Platform Admin, 9 Dec 2026 19:47 AEDT (chat), speed-only, same inputs and results, why: validator read-backs time out; completion approved by the Platform Admin 13 Dec 2026 (APPROVAL 1, relayed in the S1-Build chat 13:47 AEDT)')
  expect(M).toContain("select security.consumer_api_rebaseline_v1('Platform Admin 9 Dec 2026 19:47 AEDT (chat, relayed by COORD): speed-only change")
})

test('only the identifier lookup changes: three exact-once edits, each OR with a sub-select becomes the union of indexed lookups', () => {
  expect(olds).toHaveLength(3)
  expect(news).toHaveLength(3)
  for (const o of olds) expect(o).toMatch(/or d\.course_id in \(select i\.course_id from catalogue\.course_identifiers i/)
  for (const n of news) {
    for (const part of UNION) expect(n).toContain(part)
    expect(n).not.toMatch(/or d\.course_id in \(select i\.course_id/)
  }
  expect(news[0]).toContain('select count(*) into v_matches from (')
  expect(news[1]).toContain('order by (lower(d.course_stable_key)=lower(btrim(p_identifier))) desc, d.course_stable_key limit 1;')
  expect(M).toContain("raise exception 'G3 speed change: edit % of % is not found exactly once', e.n, e.sig;")
})

test('live bodies before and after are checked by md5; nothing else is created, dropped or deleted', () => {
  for (const md of ['190f74ae6f0cb458f67af42b1a0080bb', 'f667a4ea0eec2f10bc24adff0cbd879c', '179346ca9ecbb5c42249e120d734f896', 'c275629074420567f60ea4bf8f46ece0'])
    expect(M).toContain(`'${md}'`)
  expect(M).not.toMatch(/create\s+(or\s+replace\s+)?(function|view|table|index)/i)
  expect(M).not.toMatch(/\b(drop|alter)\s+(function|table|view)\b/i)
  expect(M).not.toMatch(/\bdelete\s+from\b/i)
  expect(M).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
