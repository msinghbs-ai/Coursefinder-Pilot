// Guards: CF-247 s2325 Scholarship-SeriesAcrossYears (UPDATE-CYCLE-V743.md section 5 piece 3): closed awards are taken off by a named list of ids; the next round takes the place; the same round writes nothing; a failed one changes nothing.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2325_scholarship_series_across_years.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2325_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const close = bodyOf('scholarship_close_named_v1'), next = bodyOf('scholarship_next_round_v1'), change = bodyOf('scholarship_round_change_v1'), feeds = bodyOf('scholarship_feeds_agree_v1'), back = bodyOf('scholarship_round_put_back_v1'), rounds = bodyOf('scholarship_rounds_v1')
const t = fs.readFileSync('supabase/tests/s2325_scholarship_series_across_years.sql', 'utf8')

test('one exact replacement on the live definition; nothing dropped, scheduled or set; the route that closes all is not used', () => {
  expect(sql).toContain('dc2d742d9e60ce00210da479c6ce1485'); expect(sql).toContain('is not found exactly once')
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)/i)
  expect(code).not.toMatch(/scholarship_(expire|auto_publish|publish_batch)_v1/)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('both routes are a preview unless asked to write, for named awards only, and only the service role may call them', () => {
  expect(code.match(/p_preview boolean default true/g)).toHaveLength(2)
  for (const b of [close, next, change, feeds, back]) expect(b).toContain("coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'")
  for (const b of [close, next]) expect(b).toContain("raise exception 'INVALID_INPUT: name the awards'")
  expect(close).toContain("'govern.withdraw_max_rows'")
})

test('an award that is not closed, or that may be open, is held by name', () => {
  for (const w of ['UNKNOWN_AWARD', 'NOT_SHOWN', 'NO_CLOSING_DATE', 'NOT_CLOSED', 'ROLLING', 'OPEN_ROUND_ON_RECORD', 'LATER_ROUND_ON_PAGE']) expect(close).toContain(`'${w}'`)
  expect(close).toContain('security.scholarship_closed_v1(s.application_close_date, s.application_close_precision)')
})

test('every change has its receipt and is read back on both feeds inside the award\'s own step', () => {
  expect(change).toContain('insert into pipeline.admin_control_events'); expect(change).toContain("raise exception 'around:MANUAL_LOCK")
  expect(feeds).toContain('public.website_v3_scholarship(v_key)'); expect(feeds).toContain('public.zoho_v3_scholarships_top('); expect(feeds.match(/around:CONSUMER_MISMATCH/g).length).toBeGreaterThanOrEqual(3)
  expect(close.indexOf('scholarship_round_change_v1(')).toBeLessThan(close.indexOf('scholarship_feeds_agree_v1(v_id, false)'))
  expect(next).toContain('scholarship_feeds_agree_v1(v_first, true)'); expect(next).toContain('scholarship_feeds_agree_v1(v_other, false)')
})

test('the next round: the page writer that exists, the publishing checks, no award a person took off, and the same round writes nothing', () => {
  expect(next).toContain('security.scholarship_sweep_apply_v1(v_id)'); expect(next).toContain('security.scholarship_publishability_for_v1(array[v_first])')
  for (const w of ['NEVER_SHOWN', 'NO_NEXT_ROUND', 'TAKEN_OFF_BY_A_PERSON', 'NOT_PUBLISHABLE', 'ROUND_NOT_WRITTEN', 'WOULD_SHOW_NEXT_ROUND', 'NEXT_ROUND_SHOWN', 'UNCHANGED']) expect(next).toContain(w)
  expect(next.indexOf("v_why := 'UNCHANGED'")).toBeLessThan(next.indexOf('scholarship_round_change_v1('))
})

test('a series has no year in its name; an open round comes first; the year in force is read, not written here', () => {
  expect(rounds).toContain('partition by q.provider_id, q.series order by q.closed'); expect(rounds).toContain('security.d74_reporting_year_v1()')
  expect(sql).toContain('left join security.scholarship_rounds_v1(p_ids) ed on ed.scholarship_id = s.id')
})

test('a change goes back only while the award is as it left it; the proof covers lines 6, 7 and 8', () => {
  expect(back).toContain("then v_why := 'CHANGED_SINCE'"); expect(back).toContain("'corrects_event', v_id")
  for (const w of ['line 6', 'line 7', 'line 8']) expect(t).toContain(w)
  expect(t).toContain("raise exception 'CF-DBTEST-PASSED s2325: ")
})
