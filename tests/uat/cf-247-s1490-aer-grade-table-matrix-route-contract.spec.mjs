// Guards: CF-247 s1490 (prompt 2 Dec 2026 20:30 AEDT, deliverable 2: grade tables to the entry-matrix route, not higher row limits): a refused corrected course read over the row limit whose rows are mostly minimum grades (setting aer.matrix_route_grade_share) is mapped as a HELD, INACTIVE entry matrix source by the Platform Admin attach step (postgres only, count and md5 guarded, mirrored from v1); no fetch, no AI, nothing admitted, no Layer 4 item, lock or live source changed; long-note and mixed pages are not routed
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261212055000_cf247_s1490_aer_grade_table_matrix_route.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('the candidate rule: over the row limit and mostly minimum grades (a setting), first read pending, stored HTML copy, no hand lock, not routed', () => {
  expect(code).toContain("where x.n > security.course_entry_max_rows_v1(p_provider)")
  expect(code).toContain("and x.g::numeric / x.n >= security.pipeline_num_v1('aer.matrix_route_grade_share', 0.5)")
  expect(code).toContain("join pipeline.layer4_review_items l on l.id = x.old_item_id and l.status = 'pending'")
  expect(code).toContain("and a.mime_type like 'text/html%'")
  expect(code).toContain("m.field in ('official_url', 'course_url'))")
  expect(code).toContain("('pipeline', 'aer.matrix_route_grade_share',")
})

test('the attach step is v1 over the new candidates: Platform Admin only, guarded, held and inactive, no fetch or AI', () => {
  const att = code.slice(code.indexOf('create or replace function security.aer_matrix_route_attach_v2'), code.indexOf("comment on function security.aer_matrix_route_attach_v2"))
  expect(att).toContain("if current_user <> 'postgres' then raise exception 'mapping a course page as a matrix source is a Platform Admin step'; end if;")
  expect(att).toContain("raise exception 'count and md5 guard: % candidates (md5 %), expected % (md5 %); nothing changed'")
  expect(att).toContain("values (p_provider, r.url, left(r.course_title, 200), 1, 'manual', 'inactive', 'stored',")
  expect(att).toContain("'fetch', false, 'ai', false,")
  expect(code).toContain("'90e26807e0118a35fd429495fb39e264'")
  expect(code).not.toMatch(/aer_matrix_route_activate_v1\(/)
})

test('nothing else changes: Layer 4, live sources, locks, cron, admitted rows and G3 are asserted', () => {
  for (const s of ["raise exception 'post-check: a mapped page is not held and inactive'", "raise exception 'post-check: a live matrix source changed'", "raise exception 'post-check: a Layer 4 item changed'", "raise exception 'post-check: locks, cron or admitted rows changed'", "raise exception 'post-check: consumer API drift %'"]) expect(code).toContain(s)
  expect(code).not.toMatch(/update pipeline\.layer4_review_items|delete from|course_entry_requirements set/i)
  expect(m).toMatch(/^-- Replaces: nothing/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
})
