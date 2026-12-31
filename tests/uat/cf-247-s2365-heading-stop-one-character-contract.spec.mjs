// Guards: CF-247 s2365 HeadingStop-OneCharacter (COORD-S1 release 648 §2): a stop heading may be one character, and then it closes only a whole line
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const file = readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2365_heading_stop_one_character.sql'))
const sql = readFileSync(`supabase/migrations/${file}`, 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')
const map = readFileSync('supabase/functions/coverage-sweep/aer-table-map.ts', 'utf8')
const acc = readFileSync('cloudflare/reader-burst/container/ops/op-accordion.ts', 'utf8')
const clause = readFileSync('cloudflare/reader-burst/container/ops/op-entry-clause.ts', 'utf8')

test('the grammar lets the stop alone be one character, by a guarded edit', () => {
  expect(sql).toContain("'security.aer_heading_section_problem_v1(jsonb)'::regprocedure, '5d5d88b477080fdd7e45d7e4931f48c1'")
  expect(sql).toContain("execute ok_list into v using p->'section'->'stop', 1, 1;")
  expect(code).not.toMatch(/'start', 1, 1|'contains', 1, 1|\b(drop|truncate|delete from|create temp|cron\.schedule|reader_rule_set_v1\()\b/i)
})

test('a one-character stop closes only a whole line in every reader', () => {
  const m = map.match(/export const stopCloses = \(k: string, w: string\) => (.*?);/)
  expect(m?.[1]).toBe('k === w || (w.length >= 2 && k.startsWith(w))')
  const stopCloses = new Function('k', 'w', `return ${m[1]}`)
  expect(stopCloses('9', '9')).toBe(true)
  expect(stopCloses('9 months full-time', '9')).toBe(false)
  expect(stopCloses('english language requirements apply', 'english language requirements')).toBe(true)
  expect(map).not.toMatch(/stops\.some\(\(w\) => k === w \|\| k\.startsWith\(w\)\)/)
  expect(map.match(/stopCloses\(k, w\)/g)?.length).toBe(2)
  expect(acc).toContain('k === w || (w.length >= 2 && k.startsWith(w))')
  expect(clause).toContain('stop.has(l)')
})

test('the edge grammar matches the database grammar', () => {
  expect(map).toContain('sc.stop.every((w) => typeof w === "string" && w.trim().length >= 1 && w.length <= 120)')
  expect(map).toContain('if (!phrases(sc.start, 1)) return "section.start is a list of 1 to 20 headings (2 to 120 characters)"')
})
