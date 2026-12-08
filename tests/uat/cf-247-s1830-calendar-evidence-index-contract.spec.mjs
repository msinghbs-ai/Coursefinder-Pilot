// Guards: CF-247 s1830 (DEVB-20261208-042): the academic-calendar lookup of svc_ondemand_submit_v1 is served by a partial index on the calendar evidence's provider (it scanned all of pipeline.evidence_artifacts, about 1 s per submit); nothing else changes, nothing dropped, no consumer API change
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213280000_cf247_s1830_calendar_evidence_index.sql', 'utf8')

test('a partial index on the provider of calendar evidence, and nothing else', () => {
  expect(M).toContain(`create index if not exists evidence_artifacts_calendar_provider_idx on pipeline.evidence_artifacts ((metadata ->> 'provider_id'))`)
  expect(M).toContain(`where (metadata ->> 'source_kind') = 'academic_calendar' and storage_path is not null;`)
  expect(M).toMatch(/comment on index pipeline\.evidence_artifacts_calendar_provider_idx is/)
  expect(M).not.toMatch(/create or replace function|alter table|^\s*(drop|delete|truncate|update|insert)\s/im)
  expect(M).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(fs.readFileSync('tests/fixtures/s1830/s1830-tests.sql', 'utf8')).toContain('evidence_artifacts_calendar_provider_idx')
})
