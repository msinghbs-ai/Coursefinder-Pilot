// Guards: CF-247 s2334 EntryResolve-LevelEquivalentLength (COORD-S1 release 554, section 4): a course takes another level's entry rows only when it is long enough, by a setting that ships as 0
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const file = readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2334_entry_level_equivalent_length.sql'))
const sql = readFileSync(`supabase/migrations/${file}`, 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')

test('the length is a setting and ships as 0: no answer changes by the release', () => {
  expect(sql).toMatch(/'entry\.level_equivalent_min_months'[\s\S]*?'number', '0'::jsonb, 0, 60, 'months'/)
  expect(sql).toContain("security.pipeline_num_v1('entry.level_equivalent_min_months', -1) <> 0 then raise exception")
})

test('a course without a length keeps the rows', () => {
  const at = sql.indexOf('create function security.entry_level_equivalent_applies_v1(p_course'), b = sql.slice(at, sql.indexOf('$function$;', at))
  expect(b).toContain('security.portal_duration_months_v1(c.duration_value, c.duration_unit) >=')
  expect(b).toMatch(/coalesce\(\(select[\s\S]*, true\)/)
})

test('only the v3 resolver asks, by one exact replacement; the frozen one is checked to stand', () => {
  expect(code.match(/entry_resolve_v3\(uuid,text\)/g)?.length).toBeGreaterThan(1)
  expect(sql).toMatch(/length\(replace\(d, a, ''\)\)\) \/ length\(a\) <> 1 then raise exception/)
  expect(sql).toContain('the frozen resolver changed')
  expect(code).not.toMatch(/create or replace function security\.entry_resolve_v1|\b(drop|truncate|delete from|create temp|cron\.schedule)\b/i)
})
