// Guards: CF-247 s1566 (job productivity P1 correction; Platform Admin assignment "Every process must prove it produces", 3 Dec 2026 06:36, re-run 13:47):
// each process's own answer words decide produced, examined and held (pipeline.process_outcome_keys) before the s1552 generic words, so a producing lane
// raises no false DR-19 zero-output flag and a lane that looks at work and holds all of it shows Running, no output (not Idle).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261213036000_cf247_s1566_process_outcome_key_map.sql', 'utf8')

test('the collector is replaced only on its expected live definition and maps answers with the process key map first', () => {
  expect(SQL).toContain("'44681cad61efc1e7ce8f92cc04ec5c1a'")
  expect(SQL).toContain('security.process_outcome_normalise_v2(k.code, k.payload)')
  expect(SQL).toMatch(/if v_map = '\{\}'::jsonb then return security\.process_outcome_normalise_v1\(p\); end if;/)
})

test('the lanes read on 3 Dec are mapped: products counted, held-only work counted as examined', () => {
  for (const row of ["('page-text', 'done', 'produced', 'captured'", "('coverage-ai-match', 'chosen', 'produced', 'linked'",
                     "('course-link-search-worker', 'found', 'produced', 'found'", "('layer4-auto-admit', 'held', 'examined_held'",
                     "('provider-basis-rule-admit', 'not_matched', 'examined_held'", "('fee-reader', 'queued', 'produced', 'sent'"]) expect(SQL).toContain(row)
})

test('flags follow the corrected figures; nothing is switched on or dropped', () => {
  expect(SQL).toContain('r := security.process_outcomes_collect_v1();')
  expect(SQL).toMatch(/^-- Replaces: /m)
  expect(SQL).toMatch(/^-- Retires: /m)
  expect(SQL).not.toMatch(/cron\.(schedule|alter_job)|^\s*(delete from|drop )/im)
})
