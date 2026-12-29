// Guards: CF-247 s2294 Admit-EnglishNamedCourses (COORD-S1 releases 471 §4, 476 §2): Admit now fills the English scores of named courses only from the D74 proof of their own bound page; only ROW_VERIFIED with all four parts, first fill only, never a default; a lock, a waiting item, a live score or a score taken back before holds; the batch writer is not used
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2294_admit_english_named_courses.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2294_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const proofs = bodyOf('admit_now_english_proofs_v1'), writer = bodyOf('admit_now_english_v1'), step = bodyOf('admit_now_english_step_v1'), t = fs.readFileSync('supabase/tests/s2294_admit_english_named_courses.sql', 'utf8')

test('six exact replacements on the live definitions; nothing dropped, scheduled or set; the batch writer is not called', () => {
  for (const m of ['b8476137140142e1bb78126fff0668d1', '1ebe40a44ed96ff6402d268884e65642', 'e52b803facbb96e8ac144dc4f398c412', "is not found exactly once'"]) expect(sql).toContain(m)
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)|create or replace function (public|api)\.|d74_english_batch_v1/i)
  const writes = [...new Set([...code.matchAll(/\b(?:insert\s+into|update)\s+((?:pipeline|catalogue|ref|search|api)\.\w+)/gi)].map((m) => m[1]))].sort()
  expect(writes).toEqual(['catalogue.course_english_requirements', 'pipeline.admin_control_events', 'pipeline.component_register', 'pipeline.field_supersessions'])
})

test('the proofs only read: the two D74 proofs of the one bound page, from a fresh signed read of the same bytes with the active English mapping', () => {
  expect(proofs).not.toMatch(/\b(insert\s+into|update\s+\w+\.|delete\s+from)/i)
  for (const f of ['security.d74_english_proofs_pick_v1(r.pid, j.id, v_year)', 'security.d74_english_test_proofs_ck_v1(r.pid, j.id, v_year)', "security.d74_job_mapping_qualified_v1(r.pid, k.id, 'english')", 'x.evidence_sha256 = r.content_hash', "'d74.intake_lookback_days'"]) expect(proofs).toContain(f)
  expect(proofs.match(/set_config\('cf\.d74_proof_pages'/g)).toHaveLength(2)
})

test('each hold has its name, and a proof needs four parts', () => {
  for (const n of ['COURSE_NOT_ACTIVE', 'ENGLISH_ALREADY_LIVE', 'MANUAL_LOCK', 'LAYER4_PENDING', 'COURSE_HELD_BY_LAYER4', 'NO_BOUND_PAGE', 'PAGE_REFUSED', 'SHARED_PAGE', 'IDENTITY_NOT_THIS_COURSE', 'NO_FRESH_SIGNED_READ', 'MAPPING_VERSION_NOT_QUALIFIED', 'PROOF_OF_ANOTHER_COURSE', 'FOUR_PARTS_NOT_PROVED', 'SCORE_WITHDRAWN_BEFORE', 'IELTS_NOT_PROVED', 'NO_ENGLISH_ON_PAGE']) expect(proofs).toContain(`'${n}'`)
  expect(proofs).toContain("'AUDIENCE_' ||")
  expect(proofs).toContain(') <> 4')
})

test('the writer: preview by default, behind the course lock, one receipt a row, an active row never replaced, both feeds read back, each course undone alone', () => {
  expect(code).toMatch(/admit_now_english_v1\(p_courses uuid\[\], p_reason text, p_preview boolean default true\)/)
  expect(writer.indexOf('pg_advisory_xact_lock')).toBeLessThan(writer.indexOf('admit_now_english_proofs_v1'))
  expect(writer).toContain("elsif q->>'status' <> 'active' then")
  expect(writer).toContain("'contract', 'pilot_write_v1', 'by', 'admit_now_english_v1'")
  for (const f of ['public.website_v3_course(v_key)', 'public.zoho_v3_course(v_key)', 'aeng:CONSUMER_MISMATCH', 'insert into pipeline.field_supersessions']) expect(writer).toContain(f)
})

test('Admit now runs it only when named, and only for named courses', () => {
  expect(sql).toContain("if 'english' = any (v_fields) and v_scope <> 'courses' then raise exception")
  expect(step).toContain("'ENGLISH_NEEDS_NAMED_COURSES'")
  expect(sql).toContain("$b$array['deadline', 'aer', 'english']$b$")
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', '(F)', 'CF-DBTEST-PASSED s2294']) expect(t).toContain(k)
})
