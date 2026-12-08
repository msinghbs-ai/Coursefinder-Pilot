// Guards: CF-247 s1857 (COORD-20261208-482 item 3): the calendar recorder reads a start printed BEFORE its description ("Mon 22 Feb / Start of Teaching") as the last date between the period label and the start word, only when no date follows the start word and only line or table marks separate them; every other check of the recorder is unchanged.
// CF-247 s1857. supabase/migrations/20261213293100_cf247_s1857_calendar_date_before_start.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213293100_cf247_s1857_calendar_date_before_start.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('one guarded edit of the calendar recorder; nothing dropped, deleted or recorded', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("'5afd567d8d1e7619586f477ef49e066a'")
  expect(body).toContain("security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)")
  expect(body).toMatch(/anchor not found exactly once/)
  // the migration records no calendar: it only edits the recorder
  expect(body).not.toMatch(/calendar_decision_record_v1\('/)
  expect(body).not.toMatch(/insert into pipeline\.calendar_qualify_decisions/i)
})

test('the new reading applies only when no date follows the start word, and only across line or table marks', () => {
  expect(body).toMatch(/if v_best is null then\s+for v_k in reverse/)
  expect(body).toMatch(/v_pos\[v_k\] > v_ppos and v_pos\[v_k\] < v_sw/)
  expect(body).toMatch(/-- fixed: line and table marks/)
  // the existing first reading (a date after the start word) is kept as the anchor, ahead of the new one
  const a = body.indexOf('if v_pos[v_k] > v_sw then v_best := v_hits[v_k]; exit; end if;', body.indexOf('v_b constant'))
  const b = body.indexOf('s1857: a table that prints the date before')
  expect(a).toBeGreaterThan(0)
  expect(b).toBeGreaterThan(a)
})
