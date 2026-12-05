// Guards: CF-247 s1618 (COORD-20261204-119 item (3), PR-A; ruling C43, COORD-20261205-011 (3)): a reader job's receipt is complete: results for evidence outside the job's manifest are refused, a reused failure counts as a failure, and finish records every dispatched item without a result as failed (receipt missing) and takes its counts from the item rows, so results plus recorded failures equal items_total; a job closes done only when complete and repeating a finish changes nothing; a result whose claim differs from the job's current claim is refused with a typed reason and changes nothing, and a result with no claim is kept and counted unfenced
// CF-247 s1618. supabase/migrations/20261213077000_cf247_s1618_reader_job_integrity.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213077000_cf247_s1618_reader_job_integrity.sql', 'utf8')
const C = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const E = fs.readFileSync('supabase/functions/ondemand-reader-callback/index.ts', 'utf8')
const T = fs.readFileSync('tests/fixtures/s1618/c43-fence-tests.sql', 'utf8')

test('the three live definitions are checked first; every replacement is found exactly once', () => {
  expect(M).toContain("<> '72fdc7e7bdbca3270d9b7d3be807d2a8' then")
  expect(M).toContain("<> '8da15c2c8c43e46fe03a0539f451abf8' then")
  expect(M).toContain("<> '3af685373f6fee88864fac20b8178f13' then")
  expect(M.match(/not found once'; end if;/g)).toHaveLength(16)
})

test('results: only the job\'s own manifest evidence is recorded; a reused failure counts as a failure', () => {
  expect(M).toContain('from pipeline.reader_job_manifests m cross join jsonb_array_elements(m.items) e where m.job_id = p_job;')
  expect(M).toContain("if v_items is not null and not (v_items ? (x->>'evidence_id')) then v_foreign := v_foreign + 1; continue; end if;")
  expect(M).toContain("if coalesce(x->>'status', 'failed') <> 'ok' then v_fail := v_fail + 1; end if;  -- s1618: a reused failure is a failure")
  expect(M).toContain("'foreign', v_foreign, 'unfenced', v_unfenced, 'claim_refused', v_refused, 'refusals', v_refusals, 'acked', v_acks);")
})

test('finish: dispatched items without a result are recorded as failed (missing); counts come from the rows; a repeat changes nothing', () => {
  expect(M).toContain("select p_job, ev.id, j.route, 'none', 'new', 'failed', 'missing'")
  expect(M).toContain('ev.storage_path is not null and ev.content_hash ~ \'^[0-9a-f]{64}$\'')
  expect(M).toContain('on conflict (job_id, evidence_id) do nothing;')
  expect(M).toContain("update pipeline.reader_jobs set items_done = v_rows, items_failed = v_failed, items_missing = v_missing + greatest(j.items_total - v_rows, 0) where id = p_job;")
  expect(M).toContain("'unaccounted', greatest(j.items_total - v_rows, 0), 'complete', v_rows = j.items_total);")
  // the reconciliation runs before the job's state is set, so a finish never closes a job on stale counts
  const body = M.slice(M.indexOf('-- (b) finish'))
  expect(body.indexOf('insert into pipeline.reader_job_items')).toBeLessThan(body.indexOf("'unaccounted', greatest"))
  // done only when complete; a closed job keeps its state, time and single run row
  expect(M).toContain("when state in ('done', 'failed') then state when p_ok and v_rows >= j.items_total then 'done' else 'failed' end,")
  expect(M).toContain('wall_ms = coalesce(wall_ms, p_wall_ms), finished_at = coalesce(finished_at, now()),')
  expect(M).toContain("and not exists (select 1 from pipeline.cloudflare_reader_runs x where x.result->>'job_id' = p_job::text);")
})

test('C43: a result whose claim is not the current one is refused with a typed reason; no claim is kept and counted unfenced', () => {
  for (const why of ['CLAIM_STALE', 'CLAIM_WRONG_GENERATION', 'CLAIM_RECLAIMED', 'CLAIM_MALFORMED']) expect(M).toContain(`'${why}'`)
  expect(M).toContain("if v_claim is null or jsonb_typeof(v_claim) <> 'object' or v_cur_id is null then")
  expect(M).toContain('v_fenced := false; v_unfenced := v_unfenced + 1;')
  expect(M).toContain("continue;  -- not recorded, not acknowledged; nothing already recorded changes")
  expect(M).toContain("c.state = 'active'")
  // a refusal is no heartbeat
  expect(M).toContain("heartbeat_at = case when v_new + v_reuse + v_dup > 0 then now() else heartbeat_at end,")
  expect(M).toContain('create table if not exists pipeline.reader_job_fence_refusals (')
  expect(M).toContain('alter table pipeline.reader_job_fence_refusals enable row level security;')
  expect(M).toContain("'current', case when not v_stop then (select jsonb_build_object('claim_id', r.claim->>'claim_id', 'generation', (r.claim->>'generation')::bigint)")
  expect(M).toContain("count(i.job_id) filter (where i.receipt = 'result' and i.fenced is not true) results_unfenced,")
})

test('C43: the dispatch sends the claim, the container returns its current claim, the callback puts it on each result', () => {
  expect(E).toContain('claim: claimOf(g.claim), items: signed });')
  expect(E).toContain('const results = withClaim(cleanText(b.results || []) as any[], b.claim) as any[];')
  expect(E).toMatch(/const VERSION = "ondemand-reader-callback-v1\.5\.\d+";.*v1\.5\.0 \(s1618, C43\)/)  // s1637 moved the callback to v1.5.1 (error codes); the s1618 claim sending stays
  expect(C).toContain('const cur = claimOf(hb?.current);')
  expect(C).toContain('let ack = await this.callback("results", j.id, { results: [res] }, claim).catch(() => null);')
  expect(C).toContain('await this.callback("finish", j.id, { ok: true, wall_ms: active, physical_stopped: true }, claim);')
})

test('C43: the executed cases cover plan section 5 for PR-A', () => {
  for (const n of ['valid fenced result recorded', 'evidence outside the manifest refused', 'CLAIM_WRONG_GENERATION', 'heartbeat renews', 'CLAIM_STALE',
    'refusals leave earlier results unchanged', 'repeated callback recorded once', 'unfenced result kept', 'CLAIM_RECLAIMED', 'CLAIM_MALFORMED',
    'repeat is idempotent', 'short job closes failed', '6a96f851', 'da7dd840', 'be13cf0f', '8f77d6c2']) expect(T).toContain(n)
})

test('receipt columns are additive and the receipt view states completeness', () => {
  expect(M).toContain("add column if not exists receipt text not null default 'result' check (receipt in ('result', 'missing'));")
  expect(M).toContain('add column if not exists items_missing integer not null default 0;')
  expect(M).toContain('create view pipeline.reader_job_receipts_v1 with (security_invoker = true) as')
  expect(M).toContain('count(i.job_id) = j.items_total complete')
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
