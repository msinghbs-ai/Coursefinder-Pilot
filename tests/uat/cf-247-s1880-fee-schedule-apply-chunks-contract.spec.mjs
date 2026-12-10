// Guards: CF-247 s1880, PR C "Fee-list apply in chunks" (approved by name, Platform Admin 10 Dec 2026 10:42 AEDT; COORD-20261210-1045-DEVB): fee-schedule-etl applies a registered fee list in chunks of the pipeline setting reading.fee_schedule_apply_rows, cut only between course codes, with the same function and proofs per row; a refusal that holds for the whole list stops the request
// CF-247 s1880. supabase/functions/fee-schedule-etl/index.ts, apply-chunks.ts; supabase/migrations/20261214121000_cf247_s1880_fee_schedule_apply_chunks.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const E = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const M = fs.readFileSync('supabase/migrations/20261214121000_cf247_s1880_fee_schedule_apply_chunks.sql', 'utf8')
const { applyChunks, stopsTheList, sumNative, sumVerified } = await import(pathToFileURL('supabase/functions/fee-schedule-etl/apply-chunks.ts').href)

test('the chunk size is a pipeline setting with a range, unit and used_by, read by the worker through svc_worker_settings_v1', () => {
  expect(M).toMatch(/'pipeline', 'reading\.fee_schedule_apply_rows'/)
  expect(M).toMatch(/'number', '\d+'::jsonb, \d+, \d+, 'rows a call', \d+, 'Job sizes', 'fee-schedule-etl/)
  expect(M).toMatch(/svc_worker_settings_v1\(\) \? 'reading\.fee_schedule_apply_rows'/)
  expect(E).toMatch(/c\.rpc\("svc_worker_settings_v1", \{\}\)/)
  expect(E).toMatch(/\["reading\.fee_schedule_apply_rows"\]/)
  // no fixed size in the worker: the chunks come from the setting only
  expect(E).toMatch(/applyChunks\(rowsOut, chunkRows\)/)
  expect(E).not.toMatch(/applyChunks\([^)]*,\s*\d+\)/)
})

test('both apply functions are called once per chunk, never with the whole list', () => {
  expect(E).toMatch(/c\.rpc\("svc_fee_schedule_apply_verified_v1", \{[\s\S]*?p_rows: chunks\[i\] \}\)/)
  expect(E).toMatch(/c\.rpc\("svc_fee_schedule_apply", \{[\s\S]*?p_rows: chunks\[i\] \}\)/)
  expect(E).not.toMatch(/svc_fee_schedule_apply(_verified_v1)?", \{[^}]*p_rows: parsed\.rows/)
  expect(E).toMatch(/if \(verified && stopsTheList\(part\)\) break;/)
  expect(Number(E.match(/const VERSION = "fee-schedule-etl-v0\.9\.(\d+)"/)?.[1])).toBeGreaterThanOrEqual(18)
})

test('a chunk is cut only between course codes, codes in order, and never holds more rows than the setting unless one code alone does', () => {
  const rows = [
    { course_cricos: '000003C', amount: 3 }, { course_cricos: '000001A', amount: 1 }, { course_cricos: '000002B', amount: 2 },
    { course_cricos: '000001A', amount: 9 }, { course_cricos: '000004D', amount: 4 }, { course_cricos: '000002B', amount: 2 }, { course_cricos: '000002B', amount: 2 },
  ]
  for (const size of [1, 2, 3, 4, 10]) {
    const chunks = applyChunks(rows, size)
    expect(chunks.flat()).toHaveLength(rows.length)
    const seen = new Map()
    chunks.forEach((c, i) => {
      const codes = new Set(c.map((r) => r.course_cricos))
      if (codes.size > 1) expect(c.length).toBeLessThanOrEqual(size)
      for (const k of codes) { expect(seen.has(k)).toBe(false); seen.set(k, i) }
    })
    expect([...seen.keys()]).toEqual([...seen.keys()].sort())
  }
  // a code listed twice with different fees stays in one call, so the per-code check still sees both rows
  const twice = applyChunks(rows, 1).find((c) => c[0].course_cricos === '000001A')
  expect(twice.map((r) => r.amount)).toEqual([1, 9])
  expect(() => applyChunks(rows, 0)).toThrow()
})

test('only a refusal that holds for the whole list stops the request; a chunk with no eligible row does not', () => {
  expect(stopsTheList({ applied: 0, reason: 'EXACT_SCHEDULE_QUALIFICATION_MISSING' })).toBe(true)
  expect(stopsTheList({ applied: 0, reason: 'VALIDATOR_QUALIFICATION_REQUIRED' })).toBe(true)
  expect(stopsTheList({ applied: 0, reason: 'NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS' })).toBe(false)
  expect(stopsTheList({ applied: 3, receipts: [1, 2, 3] })).toBe(false)
})

test('the chunks add up to one answer with the keys a single call gave', () => {
  const n = sumNative([{ applied: 2, superseded_older: 1, skipped: 1, skipped_detail: [{ code: 'x' }], source_id: 's', evidence_id: 'e' },
                       { applied: 3, superseded_older: 0, skipped: 0, skipped_detail: [] }], 50)
  expect(n).toMatchObject({ applied: 5, superseded_older: 1, skipped: 1, skipped_detail: [{ code: 'x' }], source_id: 's', evidence_id: 'e', chunks: 2, chunk_rows: 50 })
  const v = sumVerified([{ applied: 2, receipts: [1, 2], native_result: { applied: 2, source_id: 's' }, publication: { ok: true } },
                         { applied: 0, reason: 'NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS' }], 50)
  expect(v).toMatchObject({ applied: 2, receipts: [1, 2], chunks: 2, chunk_rows: 50 })
  expect(v.reason).toBeUndefined()
  expect(v.per_chunk).toEqual([{ applied: 2 }, { applied: 0, reason: 'NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS' }])
  const stop = sumVerified([{ applied: 0, reason: 'EXACT_SCHEDULE_QUALIFICATION_MISSING' }], 50)
  expect(stop).toMatchObject({ applied: 0, reason: 'EXACT_SCHEDULE_QUALIFICATION_MISSING', chunks: 1 })
})
