// Guards: CF-247 s1965 Engine-WriterSharedPageIdentityAndClassification (Platform Admin by name 16 Dec 2026 06:16, "Approve implementation and review-only PR"; COORD-S1 06:21 reservation): a writer row whose proof names no course is labelled binding_missing (or domestic_view), never other_course; other_course means a row proved for a different, named course; the label change never offers, admits or writes a key.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = fs.readFileSync('supabase/migrations/20261217174400_cf247_s1965_writer_shared_page_classification.sql', 'utf8')
const CASE = fs.readFileSync('tests/fixtures/s1965/classify-test.sql', 'utf8')

test('the migration edits only the reviewed settlement body, and only its current-row label', () => {
  expect(MIG).toContain("<> 'ec80adda52deef8ec3d8f4d1fd85b925' then")
  expect(MIG).toContain("raise exception 's1965: security.admit_no_decision_settle_v1 is not the reviewed body'")
  // one guarded text edit: the anchor is the old other_course line, kept after the new no-course line
  expect((MIG.match(/select pg_temp\.edit\(/g) || []).length).toBe(1)
  const anchor = "$a$                when i.course_id is not null and cur.c is distinct from i.course_id then 'other_course'$a$"
  expect(MIG).toContain(anchor)
  const after = MIG.slice(MIG.indexOf(anchor) + anchor.length)
  const noCourse = after.indexOf("when cur.c is null then case when cur.r = 'DOMESTIC_VIEW_SELECTED' then 'domestic_view' else 'binding_missing' end")
  const other = after.indexOf("when i.course_id is not null and cur.c is distinct from i.course_id then 'other_course'$b$")
  expect(noCourse).toBeGreaterThan(-1)
  expect(other).toBeGreaterThan(noCourse)
  // the state, reason, offer and write logic are not touched: no edit names them
  for (const word of ["state = case", "reason = case", "NO_WRITER_DECISION", "next_at", "insert into", "update pipeline"]) expect(after).not.toContain(word)
  expect(MIG).toContain('s1965 read-back: the no-course label is missing or comes after other_course')
})

test('housekeeping: Replaces and Retires lines, nothing dropped or deleted, no catalogue value', () => {
  expect(MIG).toMatch(/^-- Replaces: security\.admit_no_decision_settle_v1 \(guarded text edit\)$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  expect(MIG).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema)\b|\bdelete\s+from\b|cron\.schedule/i)
  expect(MIG).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b/i)
})

test('the reproduction case (run on a disposable database, rolled back): no course, another course, own course, domestic view, no reason', () => {
  expect(CASE).toMatch(/^begin;/m)
  expect(CASE.trim().endsWith('rollback;')).toBe(true)
  for (const r of ["'OFFICIAL_COURSE_BINDING_MISSING'", "'DOMESTIC_VIEW_SELECTED'", 'null::uuid, null::text']) expect(CASE).toContain(r)
  expect(CASE).toContain('security.admit_no_decision_settle_v1(990001')
})
