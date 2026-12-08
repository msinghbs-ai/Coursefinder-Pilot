// Guards: CF-247 s1820 (COORD-20261208-441 item 2; D51/D52 spend reported; G1; G2): only for the confirmed intended build, a qualified mapping version's sampled items that have no result there are submitted to the reader with that version's own mapping and fee year, at most once in the resubmit window, recorded and logged, run by a catalogued rollup target with batch settings; the carry-forward (s1819) then decides.
// CF-247 s1820. supabase/migrations/20261213249300_cf247_s1820_mapping_requalify_reads.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213249300_cf247_s1820_mapping_requalify_reads.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: table with purpose, settings, catalogued rollup target, register rows, nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("comment on table pipeline.mapping_requalify_reads is '")
  expect(body).toContain("values('mapping-requalify-reads',null,'select security.mapping_requalify_reads_v1()'")
  expect(body).toContain("values('mapping-requalify-reads','Platform upkeep',26,")
  for (const k of ['batch.mapping_requalify_reads', 'mapping.requalify_resubmit_hours', 'mapping.requalify_run_seconds']) expect(body).toContain(`('pipeline','${k}',`)
})

test('only the confirmed build; only missing items; the version\'s own mapping and fee year; not again inside the window', () => {
  expect(body).toContain("if v_conf.id is null then return jsonb_build_object('held', 'BUILD_NOT_CONFIRMED', 'build', v_build); end if;")
  expect(body).toContain('and q.submitted_at > now() - make_interval(hours => v_hours::integer))')
  expect(body).toContain("where mp->>'provider_id' = c.provider_id::text and mp->>'mapping_version' = c.version::text))")
  expect(body).toContain("jsonb_build_object('by_provider', jsonb_build_object(c.provider_id::text, c.mapping)), v_year,")
  expect(body).toContain("select m.fee_year into v_year from pipeline.reader_job_manifests m where m.job_id = (c.r->>'job')::uuid;")
  expect(body).toContain("values ('mapping', 'qualification_requalify_reads', 'build ' || v_build,")
})

test('a run stops submitting after the time setting; the rest go in the next run', () => {
  expect(body).toContain("if clock_timestamp() - v_t0 > make_interval(secs => v_secs::double precision) then v_more := true; exit; end if;")
})

test('field mappings only; a refused submission is kept so it waits the window', () => {
  expect(body).toContain("and v.mapping ? 'patterns'")
  expect(body).toContain("jsonb_build_object('refused', left(sqlerrm, 300)));")
})
