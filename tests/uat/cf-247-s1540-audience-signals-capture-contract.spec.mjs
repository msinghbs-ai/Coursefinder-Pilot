// Guards: capture-once retrofit R1+R2, Platform Admin decision 1A (2 Dec 2026): the detected audience signal is stored on each stored course capture separately from verified proof; proof stays unknown unless a qualified recipe writes it; the back-fill lane reads stored copies only (no fetch, no model, no new cron)
// CF-247 S1540. supabase/migrations/20261212061000_cf247_s1540_audience_signals_on_captures.sql, supabase/functions/coverage-sweep/index.ts (mode audience_stamp), audience.ts
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212061000_cf247_s1540_audience_signals_on_captures.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')
const IX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
const AU = fs.readFileSync('supabase/functions/coverage-sweep/audience.ts', 'utf8')

test('signal and proof are separate columns keyed by evidence row; proof defaults to unknown and only a qualified recipe may change it', () => {
  expect(code).toContain('create table if not exists pipeline.evidence_audience_signals (')
  expect(code).toContain("audience_proof text not null default 'unknown' check (audience_proof in ('unknown', 'international', 'shared', 'domestic'))")
  expect(code).toContain("audience_signal text check (audience_signal is null or audience_signal in ('international', 'domestic', 'toggle', 'mixed', 'none'))")
  expect(code).toContain("coalesce(current_setting('audience.proof_writer', true), '') <> 'qualified_recipe'")
  expect(code).toContain('before insert or update of audience_proof on pipeline.evidence_audience_signals')
  expect(code).toContain('comment on table pipeline.evidence_audience_signals is')
  // no lock on the busy evidence table: it is neither altered nor referenced by a foreign key
  expect(code).not.toMatch(/alter table pipeline\.evidence_artifacts|references pipeline\.evidence_artifacts/)
  // the record function writes the signal columns only
  const rec = code.slice(code.indexOf('create or replace function public.svc_audience_stamp_record_v1'), code.indexOf('revoke all on function public.svc_audience_stamp_next_v1'))
  expect(rec).toContain('on conflict (evidence_id) do update')
  expect(rec).not.toMatch(/audience_proof/)
})

test('the lane runs on the existing dispatcher with a setting for its size: no new cron job', () => {
  expect(code).toContain("insert into pipeline.field_execution_registry (lane_code, kind, legacy_job, call_sql, call_md5, schedule, priority, enabled, mode, budget_ms, expected_ms, uses_ai, owner, note)")
  expect(code).toContain("security.pipeline_num_v1(''batch.audience_stamp'', 300)")
  expect(code).toContain("('pipeline', 'batch.audience_stamp', 'Audience stamp: stored copies a run'")
  expect(code).not.toMatch(/cron\.schedule\(/)
  expect(code).not.toMatch(/\b(drop|delete from|truncate)\b/i)
})

test('the worker mode reads stored copies only and never writes proof', () => {
  expect(AU).toContain('export const AUDIENCE_DETECTOR_VERSION = "audience-signals-s1298-v1";')
  const block = IX.slice(IX.indexOf('if (mode === "audience_stamp")'), IX.indexOf('if (mode === "audience_inspect")'))
  expect(block).toContain('rpc("svc_audience_stamp_next_v1"')
  expect(block).toContain('rpc("svc_audience_stamp_record_v1"')
  expect(block).toContain('readEvidenceCopy(c, String(it.storage_path))')
  expect(block).not.toMatch(/fetchPage|firecrawl|fcx\.|useFc|openrouter|cascadeFetch|\.upload\(|audience_proof/i)
  expect(IX).toContain('const WORKER = "coverage-sweep-worker-v1.0.87"')
})

test('the report counts unknown apart and the post-check proves the guard', () => {
  expect(code).toContain("else 'unknown_not_stamped' end sig")
  expect(code).toContain("'unknown', (select count(*) from cap where sig like 'unknown%')")
  expect(code).toContain("exception when insufficient_privilege then null;")
})
