// Guards: CF-247 s1577 (DR-1 Step 1, Platform Admin direction 3 Dec 2026 16:21 AEDT): the reader container takes all on-demand parsing with no gate
// (no route switch, budget gate, yield breaker or activation step; a spend alert warns, never blocks); audit stays (jobs, items, checkpoints, per-item
// idempotency, signed callbacks); svc_ondemand_submit_v1 returns job ids at once and a job may carry one mapping per university.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213042000_cf247_s1577_dr1_container_open_submit.sql', 'utf8')
const CB = fs.readFileSync('supabase/functions/ondemand-reader-callback/index.ts', 'utf8')
const DO = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const fn = (name) => { const i = M.indexOf(`create or replace function ${name}`); return M.slice(i, M.indexOf('$fn$;', M.indexOf('$fn$', i) + 4)) }

test('the ondemand open has no route switch, budget gate or yield breaker; the kill switch, job size and slot remain', () => {
  const open = fn('security.reader_job_open_v2')
  for (const gone of ['HELD:ROUTE_OFF', 'HELD:BUDGET_GATE', 'HELD:YIELD_BREAKER', 'route_ondemand_', 'daily_usd_cap', 'breaker_jobs']) expect(open).not.toContain(gone)
  for (const kept of ['HELD:CONTAINER_OFF', 'HELD:JOB_SIZE', 'HELD:NO_SLOT', 'mdg_resource_claim_v1']) expect(open).toContain(kept)
  expect(open).toContain("'reader_spend_alert'")
  expect(open).toContain("'soft', 'raised'")
  expect(open).toContain('-- idempotent per job id')
  const hb = fn('public.svc_reader_job_heartbeat_v1')
  expect(hb).not.toContain('route_ondemand_')
  expect(hb).toContain("v_stop := security.pipeline_num_v1('cloudflare_reader.on', 0) < 1;")
})

test('audit is kept: repeats counted, items once, every submission recorded; the route is on; nothing dropped', () => {
  expect(fn('public.svc_reader_job_results_v1')).toContain('on conflict (evidence_id, route, reader_version) do nothing')
  expect(fn('public.svc_reader_job_results_v1')).toContain('items_repeated = items_repeated + v_dup')
  expect(M).toContain('create table if not exists pipeline.reader_submissions')
  expect(M).toContain('comment on table pipeline.reader_submissions is')
  expect(M).toContain("raise exception 's1577 post-check: the ondemand route is not on'")
  expect(M).not.toMatch(/\bdrop\s+(table|function|view)\b/i)
  expect(M).not.toMatch(/cron\.schedule/i)
})

test('submit returns job ids at once, resolves a pilot tag and carries one mapping per university', () => {
  const sub = fn('public.svc_ondemand_submit_v1')
  expect(sub).toContain("e.metadata->>'pilot' = any (string_to_array(replace(p_pilot_tag, ' ', ''), ','))")
  expect(sub).toContain("jsonb_build_object('mappings', v_maps)")
  expect(sub).toContain("'action', 'dispatch', 'job_id', v_job")
  expect(CB).toContain('const jobId = /^[a-f0-9-]{36}$/.test(String(b.job_id || "")) ? String(b.job_id) : crypto.randomUUID()')
  expect(CB).toContain('await c.rpc("svc_reader_job_open_v2", { p_job: jobId, ...openArgs })')
  expect(CB).toContain('provider_id: it.provider_id || null')
  expect(DO).toContain('(it.provider_id && m.settings?.mappings?.[it.provider_id]) || m.settings?.mapping || {}')
})
