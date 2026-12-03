// Guards: CF-247 s1586 (v7.2 P0, SS-Pilot consolidated handover 3 Dec 2026 21:10, Part A3): a live claim is renewed in place (never settled and
// re-claimed); one slot allocator counts legacy reads, live jobs and workers that may still run; a stale claim is cleared only by the gateway's
// signed status answer; result identity is evidence + route + reader build + settings hash, with each job's own item list; the container
// checkpoints an item only on a durable acknowledgement; qualification compares the fee period; a mapping version can be retired.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213049000_cf247_s1586_reader_p0.sql', 'utf8')
const G = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const C = fs.readFileSync('supabase/functions/ondemand-reader-callback/index.ts', 'utf8')
const W = fs.readFileSync('.github/workflows/cloudflare-reader-deploy.yml', 'utf8')

test('renewal is one in-place update and the heartbeat uses it', () => {
  expect(M).toContain('create or replace function security.mdg_resource_renew_v1(')
  expect(M).toMatch(/set claim_id = gen_random_uuid\(\), generation = x\.generation \+ 1, claimed_at = v_now/)
  const hb = M.slice(M.indexOf('create or replace function public.svc_reader_job_heartbeat_v1'), M.indexOf('-- 2. One slot allocator'))
  expect(hb).toContain('security.mdg_resource_renew_v1(v_key')
  expect(hb).not.toContain('mdg_resource_settle_v1')
  expect(hb).not.toContain('mdg_resource_claim_v1')
})

test('one allocator for legacy reads and jobs, counting ACTIVE and UNKNOWN_RUNNING workers', () => {
  expect(M).toContain("from pipeline.cloudflare_reader_runs r where r.status = 'running'")
  expect(M).toContain("c.physical_state in ('ACTIVE', 'UNKNOWN_RUNNING')")
  expect(M.match(/security\.reader_slot_choose_v1\(v_slots\)/g)?.length).toBe(2)
  expect(M).toContain("perform pg_advisory_xact_lock(hashtext('cf247 reader slot choice'))")
})

test('a stale claim is cleared only by the gateway answer', () => {
  expect(M).toContain("(p_http = 200 and v_state in ('stopped', 'done')) or (p_http = 404 and coalesce(p_answer->>'error', '') = 'NOT_FOUND')")
  expect(C).toContain('b.action === "probe"')
  expect(C).toContain('svc_reader_job_stop_proof_v1')
  expect(C).toContain('["GET", path, job, String(ts), slot, bodySha]')
})

test('result identity and each job\'s own items', () => {
  expect(M).toContain("v_label := j.reader_version || '#' || v_build || '#' || left(coalesce(j.settings_sha256, 'none'), 16);")
  expect(M).toContain('create table if not exists pipeline.reader_job_items')
  expect(M).toContain("replace(d, 'pipeline.reader_job_results', 'pipeline.reader_job_item_results')")
  expect(G).toContain('reader_build: String(this.env.READER_BUILD || "unknown")')
  expect(W).toContain('--var "READER_BUILD:${GITHUB_SHA:0:12}"')
})

test('the container checkpoints only an acknowledged item', () => {
  expect(G).toContain('ack?.ok === true && Array.isArray(ack.acked) && ack.acked.includes(it.evidence_id)')
  expect(G).toContain('const DELIVERY_TRIES = 20;')
  expect(G).not.toContain("tries + 1 >= 3")
})

test('qualification compares the period; retire is logged; nothing dropped', () => {
  expect(M).toContain("'fee_period_disagree'")
  expect(M).toContain('create or replace function security.uni_adapter_mapping_retire_v1(')
  expect(M).toMatch(/-- Replaces:/)
  expect(M).toMatch(/-- Retires:/)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
