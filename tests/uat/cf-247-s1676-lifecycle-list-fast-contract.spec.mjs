// Guards: CF-247 s1676 (COORD-20261206-211, main-green-fix): security.layer1_course_lifecycle_list_v1 reads the layer1 events by the area index and courses by primary key (no text-cast join), so the Layer 1 read it feeds stays fast; a proposal closes on a later decision or withdrawal
// CF-247 s1676. supabase/migrations/20261213106200_cf247_s1676_lifecycle_list_fast.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213106200_cf247_s1676_lifecycle_list_fast.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1676/l1-list-tests.sql', 'utf8')

test('the list joins courses by primary key, never by a text cast; withdrawals close', () => {
  expect(M).toContain("not like 'c1af61f7%'")
  expect(M).toContain('from o join catalogue.courses c on c.id = o.target::uuid')
  expect(M).not.toContain('c.id::text = e.target')
  expect(M).toContain("e.action in ('course_lifecycle_proposal', 'course_lifecycle_decided', 'course_lifecycle_proposal_withdrawn')")
  const code = M.replace(/\$(function|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1676 executed cases\. Runs only inside a rolled-back rehearsal/)
  expect(CASES).toContain('v_ms < 500')
})
