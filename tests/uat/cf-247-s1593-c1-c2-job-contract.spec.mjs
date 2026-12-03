// Guards: CF-247 s1593 (overnight brief WP4; consolidated handover Part C, PC-20261203-PILOT-CONTAINER-FIRST): every reader container job carries a C1
// input manifest written when it is dispatched (versions, mapping version and sha256, year context, calendar refs, per item evidence and sha256),
// every item result reads as C2 (per field value, status, quote, year basis), and one allocator view shows every domain's jobs.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213059000_cf247_s1593_c1_c2_job_contract.sql', 'utf8')

test('C1: a manifest table written by the submit, once per job, never updated', () => {
  expect(M).toContain('create table if not exists pipeline.reader_job_manifests')
  for (const c of ['domains text[]', 'mappings jsonb', 'year_context jsonb', 'calendar_refs uuid[]', 'items jsonb', 'settings_json_sha256 text'])
    expect(M).toContain(c)
  expect(M).toContain("comment on table pipeline.reader_job_manifests")
  expect(M).toContain('enable row level security')
  expect(M).toContain("'mapping_version', mv.version")
  expect(M).toContain("'mapping_sha256'")
  expect(M).toContain("jsonb_build_object('evidence_id', e.id, 'sha256', e.content_hash)")
  expect(M).toContain('on conflict (job_id) do nothing')
  expect(M).toMatch(/pre-check: svc_ondemand_submit_v1/)
})

test('C2: per field value, status, quote and year basis for every route', () => {
  expect(M).toContain('create or replace function pipeline.reader_c2_fields_v1')
  for (const f of ["'fee'", "'intakes'", "'cricos'", "'english'", "'delivery'", "'closing_date'", "'link'", "'description'", "'page_meta'", "'aer'", "'calendar'"])
    expect(M).toContain(f)
  expect(M).toContain("'year_basis'")
  expect(M).toContain('create or replace view pipeline.reader_job_c2_v1')
  expect(M).toContain('builds_seen')
})

test('one allocator across domains; nothing scheduled, admitted, dropped or deleted', () => {
  expect(M).toContain('create or replace view pipeline.reader_allocator_v1')
  expect(M).toContain('create or replace view pipeline.reader_slots_v1')
  for (const d of ["'fees'", "'intakes'", "'aer'", "'scholarships'", "'descriptions'", "'discovery'"]) expect(M).toContain(d)
  expect(M).not.toMatch(/cron\.schedule|^\s*(drop|delete|truncate)\b/im)
  expect(M).not.toMatch(/website_v[23]_|zoho_edge_|website_api_v2_/)
})
