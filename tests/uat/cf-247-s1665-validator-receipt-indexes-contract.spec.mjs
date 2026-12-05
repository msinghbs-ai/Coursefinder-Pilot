// Guards: CF-247 s1665 (validator lane; C58, R1): the validator's receipt lookups are indexed: partial indexes on pilot write receipts by detail row_id and entity_id (with the validator's exact receipt predicate) and on detail superseded_row_ids (GIN), and on the citing keys corrects_event, follow_up_of and original_write_event; indexes only, nothing else on the table changes, the validator md5 is untouched, nothing dropped or deleted, no CONCURRENTLY (one transaction)
// CF-247 s1665. supabase/migrations/20261213104500_cf247_s1665_validator_receipt_indexes.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213104500_cf247_s1665_validator_receipt_indexes.sql', 'utf8')
const S1664 = fs.readFileSync('supabase/migrations/20261213103500_cf247_s1664_validator_v10_oldest_and_superseded.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/s1665_validator_receipt_indexes.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('indexes only: nothing dropped, deleted or altered; no function, job or setting; no CONCURRENTLY', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: table scans for the validator's receipt lookups\./m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/alter table|create or replace function|cron\.schedule|platform_toolset_settings|concurrently|\bgrant\b/i)
  expect((body.match(/create index if not exists/g) || []).length).toBe(6)
  expect(body).toContain("using gin ((detail->'superseded_row_ids'))")
})

test('the receipt indexes carry the validator\'s exact receipt predicate, so the planner matches them', () => {
  const pred = "(detail->>'contract' = 'pilot_write_v1' or action = 'pilot_write_v1')"
  expect(body).toContain(`on pipeline.admin_control_events ((detail->>'row_id'), id)\n  where ${pred};`)
  expect(body).toContain(`on pipeline.admin_control_events ((detail->>'entity_id'), id)\n  where ${pred};`)
  expect(S1664).toContain("(x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')")
  for (const k of ['corrects_event', 'follow_up_of', 'original_write_event']) {
    expect(body).toContain(`on pipeline.admin_control_events ((detail->>'${k}'))\n  where (detail->>'${k}') is not null;`)
  }
  expect(body).toContain('CF247_S1665_POSTCHECK: an index is missing')
})

test('the integration fixture proves the planner uses the row index and an old receipt validates fast, with the qualification intact', () => {
  expect(T).toContain("if v_plan not like '%admin_control_events_pilot_row_idx%' then")
  expect(T).toContain('if v_ms > 200 then')
  expect(T).toContain("q.validator_md5 = security.pilot_write_validator_md5_v1() and q.verdict = 'pass'")
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1665/)
})
