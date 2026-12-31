// Guards: CF-247 s2368 AdmitNow-Field-Campus (COORD-S1 release 658 section 8c): Admit now takes campus for named courses, from the signed text of the bound page; every printed name must be one campus of the university's own list, one unknown name holds the course, and a campus is never guessed or added.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2368_admit_now_campus.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2368_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`create (?:or replace )?function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const proofs = bodyOf('admit_now_campus_proofs_v1'), writer = bodyOf('admit_now_campus_v1'), unread = bodyOf('admit_now_field_unread_v1')

test('stands on s2367; exact replacements; nothing dropped or scheduled', () => {
  expect(sql).toContain('s2367 (delivery) goes first'); expect(sql.match(/is not found exactly once'/g)).toHaveLength(1)
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)/i)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('campus runs only when it is named, for named courses, after delivery', () => {
  expect(sql).toContain("$b$'description', 'delivery', 'campus'];$b$")
  expect(sql).toContain("if 'campus' = any (v_fields) and v_scope <> 'courses' then raise exception")
})

test('every printed name is a campus of the university; one unknown name holds the course', () => {
  expect(proofs).toContain('security.intake_named_campus_v1(c.pid, v_name)')
  expect(proofs).toMatch(/when v_bad is not null then 'CAMPUS_NAME_UNKNOWN'/)
  expect(proofs).toContain('security.course_identity_v2(c.pid, g.id)'); expect(proofs).toContain('r.evidence_sha256 = g.content_hash')
  expect(proofs.indexOf("'PAGE_TEXT_NOT_READ'")).toBeLessThan(proofs.indexOf("'IDENTITY_NOT_THIS_COURSE'"))
  expect(code).not.toMatch(/insert\s+into\s+catalogue\.campuses|update\s+catalogue\.campuses/i)
})

test('first fill only, all or none, one receipt, both feeds read back, no default mode', () => {
  expect([...writer.matchAll(/\b(?:insert\s+into|update)\s+((?:pipeline|catalogue|ref|search|api)\.\w+)/gi)].map((m) => m[1])).toEqual(['catalogue.course_campuses', 'pipeline.admin_control_events', 'search.refresh_requests'])
  expect(writer).toContain('n <> cardinality(item.campus_ids)'); expect(writer).toContain("'contract', 'pilot_write_v1'")
  expect(writer).toContain('public.website_v2_course('); expect(writer).toContain('public.website_v3_course('); expect(writer).not.toMatch(/on_campus/)
})

test('a missing page text is asked for by the one step of the container fields', () => {
  expect(unread).toContain("'page_text_v1'"); expect(unread).toContain("d.reason = 'DELIVERY_NOT_READ'"); expect(code).not.toContain('svc_ondemand_submit_v1(')
})

test('no university or campus is written in the engine', () => { expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i) })

test('the database proof covers every part, in two countries', () => {
  const t = fs.readFileSync('supabase/tests/s2368_admit_now_campus.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', "array['AU']", "array['NZ', 'CA']", 'CF-DBTEST-PASSED s2368']) expect(t).toContain(k)
})
