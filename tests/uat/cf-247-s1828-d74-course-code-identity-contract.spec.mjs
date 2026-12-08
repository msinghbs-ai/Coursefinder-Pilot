// Guards: CF-247 s1828 (COORD-20261208-452 item 3): a D74 course page with no printed CRICOS code is identified by the university's own course code only when the job's mapping declares identity.rule course_code, only by an exact code shared with one active course's active official link, and only when every candidate agrees on one course; guarded edit.
// CF-247 s1828. supabase/migrations/20261213290600_cf247_s1828_d74_course_code_identity.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213290600_cf247_s1828_d74_course_code_identity.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('guarded edit, housekeeping; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("<> '80cc863e10a7bd968e137bc3ee452b98' then")
})

test('only a declared course_code mapping, an exact code, an active official link; printed CRICOS first', () => {
  expect(body).toContain("where mm->>'provider_id'=p_provider::text and mv.mapping #>> '{identity,rule}'='course_code')")
  expect(body).toContain("and upper(substring(l.url from cc.re))=upper(substring(e.source_url from cc.re))")
  expect(body).toContain("where not exists(select from printed_code) and cc.re is not null")
})
