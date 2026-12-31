// Guards: CF-247 s2369 AdmitNow-UniversityProfile (COORD-S1 release 658 section 8c): Admit now takes the university's own description, logo and contacts as one more step; it asks the existing workers once, writes no value itself, gives each held part its reason, and shares one set of rules with the Fill description button.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2369_admit_now_university.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2369_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`create (?:or replace )?function (?:security|public)\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const step = bodyOf('admit_now_university_v1'), button = bodyOf('admin_provider_description_fill_v1')

test('stands on s2368; the live definitions are checked; nothing dropped or scheduled', () => {
  expect(sql).toContain('s2368 (campus) goes first'); for (const m of ['36e420f6c23fa4c8d0e97bf84247afc5', '894c9e2ae2c214b6d6e4f1079da4c246']) expect(sql).toContain(m)
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)/i)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('the step writes no value of the university itself', () => {
  expect(step).not.toMatch(/update\s+catalogue\.|insert\s+into\s+catalogue\./i)
  expect([...new Set([...step.matchAll(/\binsert\s+into\s+(pipeline\.\w+)/gi)].map((m) => m[1]))].sort()).toEqual(['pipeline.admin_control_events', 'pipeline.provider_contact_checks', 'pipeline.provider_logo_finds'])
  expect(step).toContain('security.provider_description_fill_core_v1(')
})

test('the button keeps its own rank check and shares the rules', () => {
  expect(button).toContain('auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3'); expect(button).toContain('return security.provider_description_fill_core_v1(p_provider_ids, auth.uid())')
  expect(sql).toContain('the shared body still reads a signed-in person')
})

test('asked by name only, after every other field', () => {
  expect(sql).toContain("$b$'delivery', 'campus', 'university'];$b$"); expect(sql).toContain("if 'university' = any (v_fields) and jsonb_typeof(v_list) = 'string' then raise exception")
})

test('every part ends with an answer', () => {
  for (const w of ['MANUAL_LOCK', 'PROVIDER_NOT_LIVE', 'NO_WEBSITE', 'LAYER4_PENDING', 'DESCRIPTION_NOT_READ', 'LOGO_NOT_FOUND', 'LOGO_NOT_READ', 'CONTACT_NOT_FOUND', 'CONTACT_NOT_READ']) expect(step).toContain(`'${w}'`)
})

test('the database proof covers every part, in two countries', () => {
  const t = fs.readFileSync('supabase/tests/s2369_admit_now_university.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', "'D'", "'E'", "array['AU']", "array['NZ', 'CA']", 'CF-DBTEST-PASSED s2369']) expect(t).toContain(k)
})
