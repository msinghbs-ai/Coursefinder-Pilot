// Guards: CF-247 s1610 (Platform Admin 4 Dec 2026 18:40 (1)): description_summary_v1 finds the course of platform evidence whose entity_id is null through the one course bound to it in pipeline.coverage_course_pages; otherwise the item is refused with its reason, never guessed
// CF-247 s1610. supabase/migrations/20261213073000_cf247_s1610_summary_course_from_bound_page.sql, cloudflare/reader-burst/src/summary.ts
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const M = fs.readFileSync('supabase/migrations/20261213073000_cf247_s1610_summary_course_from_bound_page.sql', 'utf8')
const sm = await import(pathToFileURL('cloudflare/reader-burst/src/summary.ts').href)

test('the live definition is checked first; the select is replaced between two anchors found once each', () => {
  expect(M).toContain("<> 'c22819c12511d421b672d3b733d67753'")
  expect(M.match(/anchor not found once'; end if;/g)).toHaveLength(2)
  expect(M).toContain("if i2 <= i1 then raise exception")
})

test('the course is the evidence\'s own, or else exactly one course bound to it; anything else is refused with its reason', () => {
  expect(M).toContain("when e.entity_id is not null then e.entity_id when x.n = 1 then x.one end course_id")
  expect(M).toContain("from pipeline.coverage_course_pages cp where cp.evidence_id = e.id and cp.status = 'bound'")
  expect(M).toContain("'COURSE_NOT_BOUND'")
  expect(M).toContain("'BOUND_TO_SEVERAL_COURSES'")
  expect(M).toContain("jsonb_build_object('refused', coalesce(b.why, 'COURSE_NOT_FOUND'))")
  expect(M).toContain("'bound_via', b.via")
})

test('the gateway records a refused item as failed with the submit\'s reason, before any model call', async () => {
  let called = false
  const r = await sm.summarise({ refused: 'BOUND_TO_SEVERAL_COURSES' }, sm.SUMMARY_MODEL, async () => { called = true; return new Response('{}') })
  expect(r).toMatchObject({ ok: false, reason: 'BOUND_TO_SEVERAL_COURSES' })
  expect(called).toBe(false)
})

test('nothing dropped; the housekeeping lines are present', () => {
  expect(M).not.toMatch(/^\s*(drop|delete|truncate|alter table)\b/im)
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
})
