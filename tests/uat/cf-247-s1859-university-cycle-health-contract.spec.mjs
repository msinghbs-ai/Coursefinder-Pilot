// Guards: CF-247 s1859 (COORD-20261208-485 item 1, Platform Admin 8 Dec 2026 18:43): every university with an active mapping version is checked daily for when capture, page text, fields, D74 and read-back last completed; a stalled university is flagged on Platform health (check university_cycle, one issue each) and the flag resolves by itself; the stall days, read-back hours and look-back window are settings.
// CF-247 s1859. supabase/migrations/20261213293300_cf247_s1859_university_cycle_health.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213293300_cf247_s1859_university_cycle_health.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: lines, comment on table, catalogued job, nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).toMatch(/comment on table pipeline\.university_cycle_health is/)
  expect(body).toMatch(/insert into pipeline\.rollup_targets[\s\S]*'university-cycle-health'/)
  expect(body).toMatch(/insert into pipeline\.automation_catalogue[\s\S]*'university-cycle-health'/)
  expect(body).not.toMatch(/^\s*(drop|truncate)\s+(table|function|schema)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
})

test('the five stages are each measured, and the thresholds are settings', () => {
  for (const s of ["'capture'", "'page_text'", "'fields'", "'d74'", "'read_back'"]) expect(body).toContain(s)
  for (const k of ['health.university_cycle_days', 'health.university_cycle_readback_hours', 'health.university_cycle_lookback_days']) {
    expect(body).toContain(`security.pipeline_num_v1('${k}'`)
    expect(body).toMatch(new RegExp(`\\('pipeline','${k.replace(/\./g, '\\.')}'`))
  }
  // read-back counts only batches that wrote rows
  expect(body).toMatch(/d\.receipt_id is not null/)
})

test('flags go to Platform health and resolve by themselves', () => {
  expect(body).toMatch(/insert into pipeline\.platform_health_checks[\s\S]*'university_cycle'/)
  expect(body).toMatch(/'university_cycle:' \|\| u_rec\.provider_id/)
  expect(body).toMatch(/on conflict \(check_key\) where resolved_at is null do update/)
  expect(body).toMatch(/update pipeline\.platform_issues set resolved_at = now\(\) where check_key = 'university_cycle:'/)
})
