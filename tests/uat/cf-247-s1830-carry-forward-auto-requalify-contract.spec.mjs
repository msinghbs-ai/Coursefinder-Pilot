// Guards: CF-247 s1830 (COORD-20261208-463; COORD-20261208-441): a version whose sample reads differently on the confirmed build is re-qualified at once with the same row rule (sample_only) on the one job that read every sampled item there, once per version and job, logged; nothing is switched on by it; guarded edit.
// CF-247 s1830. supabase/migrations/20261213290900_cf247_s1830_carry_forward_auto_requalify.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213290900_cf247_s1830_carry_forward_auto_requalify.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('guarded edit and housekeeping; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("<> '6a298170ecea16ce261b943034701fb7' then")
})

test('one job, once, sample_only, logged', () => {
  expect(body).toContain("('pipeline','batch.mapping_auto_requalify',")
  expect(body).toContain("if v_rq_n < v_rq_max and jsonb_array_length(v_jobs) = 1 and not exists (select 1 from pipeline.admin_control_events ex where ex.action = 'qualification_auto_requalify'")
  expect(body).toContain("'COORD-20261208-441/463: automatic re-qualification on the confirmed build (output changed; row rule unchanged)', 'sample_only');")
  expect(body).toContain("values ('mapping', 'qualification_auto_requalify', format('%s v%s', c.provider_id, c.version),")
})
