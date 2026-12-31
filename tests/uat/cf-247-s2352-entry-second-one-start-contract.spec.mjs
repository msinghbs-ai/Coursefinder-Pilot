// Guards: CF-247 s2352 Entry-ClauseSecondSection, one start (COORD-S1 release 614 section 5): a section's heading and the sentence printed directly below it are one start, and nothing else is
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const dir = 'supabase/migrations'
const text = (end) => readFileSync(`${dir}/${readdirSync(dir).find((f) => f.endsWith(end))}`, 'utf8')
const sql = text('_cf247_s2352_entry_second_one_start.sql')
const before = text('_cf247_s2333_entry_clause_second_section.sql')
const code = sql.replace(/^\s*--.*$/gm, '')
const body = (s) => { const at = s.indexOf('function security.entry_second_block_v1('); expect(at).toBeGreaterThan(-1); return s.slice(at, s.indexOf('$function$;', at)) }

test('only a start heading whose next printed line opens with a start_prefix is set aside', () => {
  const b = body(sql)
  expect(b).toContain('lead(m.is_line) over (order by m.o) line_below from m where m.is_printed) w where w.is_heading and w.line_below)')
  expect(b).toContain('where m.is_second and not exists (select 1 from h where h.o = m.o) and m.o > (select max(x.o) from m x where x.is_text)')
})

test('more than one start still holds the course, and the count over the whole page is the one of before', () => {
  const b = body(sql)
  expect(b).toContain("when s.behind > 1 then '{\"state\": \"repeated\"}'")
  expect(b).toContain('(select count(*) from m x where x.is_second) n')
})

test('the rest of the function is word for word the one it replaces', () => {
  const kept = body(before).split('\n').slice(1).filter((l) => !l.includes(' is_second, l.z = any (v.e) is_stop from l, v),') && !l.includes('s as materialized (select min(m.o) o') && !l.includes('open: nothing ends it'))
  const now = body(sql).split('\n')
  for (const l of kept) expect(now).toContain(l)
})

test('one function, checked before and after; nothing is dropped, granted, scheduled or written', () => {
  expect(sql.match(/raise exception 's2352 (pre-flight|read-back)/g)?.length).toBe(3)
  expect(sql.match(/create or replace function/g)?.length).toBe(1)
  expect(code).not.toMatch(/\b(drop|truncate|delete from|insert into|update |grant|create temp|cron\.schedule|reader_rule_set_v1)\b/i)
})
