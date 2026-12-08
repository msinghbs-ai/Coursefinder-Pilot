// Guards: CF-247 s1834 (COORD-20261208-454/458; G3 approved change, Platform Admin 08 Dec 2026 12:58 and 13:45 AEDT): the 40 VU 2027 fees worked out from a printed per-session fee are listed in catalogue.course_fee_derivations and labelled annual_is_derived in website v2 (course and search) and v3 (through v2); value logic only (no field added, renamed, retyped or removed); no other provider is labelled; the migration carries the approval line and re-takes the consumer API baseline; edge functions unchanged
// CF-247 s1834. supabase/migrations/20261213290500_cf247_s1834_vu_derived_fee_label.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213290500_cf247_s1834_vu_derived_fee_label.sql', 'utf8')
const T = fs.readFileSync('tests/fixtures/s1834/s1834-tests.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('G3: the approval line, the pre-checks and the baseline re-take; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Consumer API change approved: Platform Admin, 08 Dec 2026 12:58 and 13:45 AEDT \(COORD chat; COORD-454\/458\): the 40 VU 2027 fees worked out from a per-session fee are labelled derived in website v2 and v3\.$/m)
  expect(body).toContain("not like 'f4043353%' then raise exception 's1834 pre-check: api.website_v2_tuition'")
  expect(body).toContain("not like 'c238f70f%' then raise exception 's1834 pre-check: website_edge_course_search_v1'")
  expect(body).toContain("select security.consumer_api_rebaseline_v1('COORD-20261208-454/458, Platform Admin 08 Dec 2026 12:58 and 13:45 AEDT:")
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(M).toMatch(/^-- Replaces: the annual_is_derived expressions/m)
  expect(M).toMatch(/^-- Retires: nothing\.$/m)
})

test('value logic only: each annual_is_derived expression keeps the course_total rule and adds OR a derivation row', () => {
  expect(body).toContain("(t.basis = 'course_total' and coalesce((select weeks from w),0) >= 52) or security.fee_is_derived_v1(p_doc.course_id, t.amount, t.fee_year))  -- s1834")
  expect(body).toContain("((p.t_basis = 'course_total' and p.duration_weeks >= 52) or security.fee_is_derived_v1(p.course_id, p.t_amount, null)) as annual_is_derived  -- s1834")
  expect((body.match(/raise exception 's1834: (tuition|search) anchor found % times'/g) || []).length).toBe(2)
  expect(body).not.toMatch(/website_v3_/)
})

test('the approved list: a commented table, exactly the 40 VU rows, each amount = per-session amount x sessions', () => {
  expect(body).toContain('create table if not exists catalogue.course_fee_derivations')
  expect(body).toContain('comment on table catalogue.course_fee_derivations is')
  expect(body).toContain("rule text not null check (rule in ('per_period_x_periods', 'one_session_whole_course'))")
  expect(body).toContain("where c.provider_id = 'bac82321-ded7-4e10-a71d-b18f3ae4d1c7'")
  expect(body).toContain('if n <> 40 or bad > 0 then raise exception')
  expect(body).toContain("join catalogue.course_fees f on f.id = x.fee_id")
  expect(body).toContain("f.status = 'active' and f.amount = x.amount")
})

test('executed cases (rolled-back rehearsal): v2, v3 and search labelled; another provider not; the shape unchanged', () => {
  expect(T).toContain("course:cricos:00124k:042907j")
  expect(T).toContain("public.website_v3_course(")
  expect(T).toContain("public.website_edge_course_search_v1(")
  expect(T).toContain("a fee of another provider is not labelled (UOW)")
  expect(T).toContain("the shape is unchanged: the same tuition keys as before")
})
