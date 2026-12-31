// Guards: CF-247 s2367 AdmitNow-Field-DeliveryMode (COORD-S1 release 658 section 8c): Admit now takes delivery for named courses, from the container's own signed answer on the bound page; first fill only, a held value gives its reason, and a missing reading is asked for once.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2367_admit_now_delivery.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2367_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`create function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const proofs = bodyOf('admit_now_delivery_proofs_v1'), writer = bodyOf('admit_now_delivery_v1'), step = bodyOf('admit_now_container_field_step_v1')

test('exact replacements on the live definitions; nothing dropped or scheduled', () => {
  expect(sql.match(/is not found exactly once'/g)).toHaveLength(1)
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)/i)
  expect(sql).toMatch(/^-- Replaces: security\.admit_now_enqueue_v1/m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('delivery runs only when it is named, for named courses, after description', () => {
  expect(sql).toContain("$b$'entry_wording', 'description', 'delivery'];$b$")
  expect(sql).toContain("if 'delivery' = any (v_fields) and v_scope <> 'courses' then raise exception")
})

test('the mode comes from the signed answer on these bytes, this build and these rules; the database reads no page text for it', () => {
  for (const w of ['r.evidence_sha256 = g.content_hash', 'r.reader_build = v_build', "->'field_shas'->>'delivery' = v_sha", 'security.course_identity_v2(c.pid, g.id)', 'security.page_audience_outcome_v1(c.pid, g.id)']) expect(proofs).toContain(w)
  expect(proofs + writer).not.toMatch(/page_text_v1|regexp_match/)
  for (const w of ['DELIVERY_NOT_SWITCHED_ON', 'DELIVERY_NOT_READ', 'DELIVERY_NOT_PRINTED', 'DELIVERY_AMBIGUOUS', 'DELIVERY_WORDS_UNKNOWN', 'CAMPUS_MODE_DISAGREES', 'DELIVERY_DIFFERS_FROM_LIVE', 'MANUAL_LOCK']) expect(proofs).toContain(`'${w}'`)
})

test('first fill only, one receipt, both feeds read back', () => {
  expect([...writer.matchAll(/\b(?:insert\s+into|update)\s+((?:pipeline|catalogue|ref|search|api)\.\w+)/gi)].map((m) => m[1])).toEqual(['catalogue.courses', 'pipeline.admin_control_events', 'search.refresh_requests'])
  expect(writer).toContain("nullif(btrim(coalesce(c.delivery_mode, '')), '') is null")
  expect(writer).toContain("'contract', 'pilot_write_v1'"); expect(writer).toContain('public.website_v2_course('); expect(writer).toContain('public.website_v3_course('); expect(writer).toContain('CONSUMER_MISMATCH')
})

test('the missing readings are asked for once and waited for', () => {
  expect(step.match(/svc_ondemand_submit_v1\(/g)).toHaveLength(1)
  expect(step).toContain('v_tries < v_checks'); expect(step).toContain('security.admit_now_named_step_v1(u.id, p_field, v_to)')
})

test('the target year is the setting\'s, never the calendar\'s', () => {
  expect(proofs).toContain('v_year integer := security.d74_reporting_year_v1()'); expect(step).toContain('p_fee_year => security.d74_reporting_year_v1()'); expect(code).not.toMatch(/extract\(year/i)
})

test('no university, country or mode word is written in the engine', () => {
  expect(code).not.toMatch(/\b(on_campus|blended|hybrid|in person|face to face)\b/i)
  expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
})

test('the database proof covers every part, in two countries', () => {
  const t = fs.readFileSync('supabase/tests/s2367_admit_now_delivery.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', "array['AU']", "array['NZ', 'CA']", 'CF-DBTEST-PASSED s2367']) expect(t).toContain(k)
})
