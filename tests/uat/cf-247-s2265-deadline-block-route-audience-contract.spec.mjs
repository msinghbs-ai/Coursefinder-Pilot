// Guards: CF-247 s2265 Deadline-BlockRouteAudienceStop (COORD-S1 release 434 §1): the central page's block route reads only from the configured audience line to the stop line, in the database function and in the reader container's operation; with neither key configured the whole page is read as before.
// The container's operation runs here on invented pages; the same cases run in the database in supabase/tests/s2265_deadline_block_route_audience.sql (rolled back).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { ENGLISH, DATE_FORMATS } from '../../cloudflare/reader-burst/test/c1/term-corpus.mjs'

const sql = fs.readFileSync('supabase/migrations/20261217229862_cf247_s2265_deadline_block_route_audience.sql', 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2265_deadline_block_route_audience.sql', 'utf8')
const BASE = ['block_heading={term} {year}', 'term=Term A', 'line_order=label_date', 'separator=:', 'deadline_label=Applications close', 'start_label=Starts']
const block = (day) => ['Term A 2031', `Applications close: ${day} May 2031`, 'Starts: 26 July 2031']
const INT = 'International applicants', DOM = 'Domestic applicants', KEYS = ['audience_line=International applicants', 'stop=Domestic applicants']
let O
test.beforeAll(async () => { O = await loadOps() })
const read = (keys, ...lines) => O.central.centralDates(lines.join('\n'), O.central.layoutOf([...BASE, ...keys], DATE_FORMATS), 2031, O.term.names(ENGLISH)).map((r) => `${r.start_date} ${r.deadline}`)
const TEN = ['2031-07-26 2031-05-10'], END = ['2031-07-26 2031-05-31']

test('only the international part gives a closing date; a block after the stop line neither gives nor contradicts one', () => {
  expect(read(KEYS, INT, ...block(10), DOM)).toEqual(TEN)
  expect(read(KEYS, INT, 'See each course', DOM, ...block(31))).toEqual([])
  expect(read(KEYS, INT, ...block(10), DOM, ...block(31))).toEqual(TEN)
  expect(read(KEYS, DOM, ...block(31), INT, ...block(10))).toEqual(TEN)
  expect(read(KEYS, ...block(31))).toEqual([])  // the audience line is configured and not printed
  expect(read(KEYS, INT.toUpperCase(), ...block(10))).toEqual(TEN)  // no stop line printed: to the end of the page
})

test('with neither key the whole page is read as before; each key works alone', () => {
  expect(read([], DOM, ...block(31))).toEqual(END)
  expect(read([], ...block(10), DOM, ...block(31))).toEqual([...TEN, ...END])
  expect(read([KEYS[0]], ...block(31), INT, ...block(10))).toEqual(TEN)
  expect(read([KEYS[1]], ...block(10), DOM, ...block(31))).toEqual(TEN)
})

test('the migration: one function, its live md5 checked, the relative route untouched, nothing dropped, no schedule or setting, no catalogue value', () => {
  const fn = sql.match(/CREATE OR REPLACE FUNCTION security\.central_term_dates_v1\([\s\S]*?AS \$function\$([\s\S]*?)\$function\$/)[1]
  expect(code.match(/create or replace function/gi)).toHaveLength(1)
  expect(code.slice(code.indexOf('$post$'))).toContain(crypto.createHash('md5').update(fn).digest('hex'))
  expect(code).toMatch(/is distinct from '81a8af9b7b58da2afe7db39aea837839'/)
  expect(fn).toMatch(/if p_layout \? 'relative_terms' then[\s\S]*central_term_relative_dates_v1\(p_text, p_layout, p_year\); return;/)
  expect(code).not.toMatch(/\bdrop\s+|\btruncate\b|\bdelete\s+from\b|create\s+(temp|table)|cron\.|platform_toolset_settings|https?:|\b\d{6}[A-Z]\b/i)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(dbt).toMatch(/raise exception 'CF-DBTEST-PASSED s2265/)
})
