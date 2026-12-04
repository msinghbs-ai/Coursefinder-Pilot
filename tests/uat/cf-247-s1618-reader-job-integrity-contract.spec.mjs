// Guards: CF-247 s1618 (COORD-20261204-119 item (3), PR-A): a reader job's receipt is complete: results for evidence outside the job's manifest are refused, a reused failure counts as a failure, and finish records every dispatched item without a result as failed (receipt missing) and takes its counts from the item rows, so results plus recorded failures equal items_total; repeating a finish changes nothing
// CF-247 s1618. supabase/migrations/20261213077000_cf247_s1618_reader_job_integrity.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213077000_cf247_s1618_reader_job_integrity.sql', 'utf8')

test('the two live definitions are checked first; every replacement is found exactly once', () => {
  expect(M).toContain("<> '72fdc7e7bdbca3270d9b7d3be807d2a8' then")
  expect(M).toContain("<> '8da15c2c8c43e46fe03a0539f451abf8' then")
  expect(M.match(/not found once'; end if;/g)).toHaveLength(9)
})

test('results: only the job\'s own manifest evidence is recorded; a reused failure counts as a failure', () => {
  expect(M).toContain('from pipeline.reader_job_manifests m cross join jsonb_array_elements(m.items) e where m.job_id = p_job;')
  expect(M).toContain("if v_items is not null and not (v_items ? (x->>'evidence_id')) then v_foreign := v_foreign + 1; continue; end if;")
  expect(M).toContain("if coalesce(x->>'status', 'failed') <> 'ok' then v_fail := v_fail + 1; end if;  -- s1618: a reused failure is a failure")
  expect(M).toContain("'foreign', v_foreign, 'acked', v_acks);")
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
})

test('receipt columns are additive and the receipt view states completeness', () => {
  expect(M).toContain("add column if not exists receipt text not null default 'result' check (receipt in ('result', 'missing'));")
  expect(M).toContain('add column if not exists items_missing integer not null default 0;')
  expect(M).toContain('create view pipeline.reader_job_receipts_v1 with (security_invoker = true) as')
  expect(M).toContain('count(i.job_id) = j.items_total complete')
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
