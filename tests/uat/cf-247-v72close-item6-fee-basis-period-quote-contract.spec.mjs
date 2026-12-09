// Guards: CF-247 RULE 0.1 approval "v7.2 close: reader gaps and self-recovery" (Platform Admin, by name, in writing, 10 Dec 2026 07:52 AEDT), item 6: D74 (security.d74_fee_proofs_v2) proves an annual fee basis from the fee quote's basis words or from the reader's period quote when that quote carries the basis words (reader rule fees.basis_patterns) and is printed on the same stored page; every other fee proof is unchanged; and (COORD addition) the fees and English admission tick is no longer starved: d74_course_pages_v1 reads stored page text from the readings table, the tick's time budget is the setting d74.fields_tick_seconds, and each field may batch up to d74.field_jobs_per_tick jobs a tick.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261214110300_cf247_v72close_fee_basis_period_quote.sql', 'utf8')

test('one exact edit of the annual basis proof, md5-checked; the period quote must be printed on the same stored page', () => {
  expect(M).toMatch(/^-- Replaces: security\.d74_fee_proofs_v2 \(pg_get_functiondef md5 935a361ebbb90541947b0ce9222107e6\): one exact edit\.$/m)
  expect(M).toContain("  if md5(v_def) <> '935a361ebbb90541947b0ce9222107e6' then")
  expect(M).toContain("      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and not coalesce(f.quote ~* cfg.basis_rx,false)\n        and not coalesce(f.fee_period_quote ~* cfg.basis_rx and security.gdam_printed_v1(f.printed,f.fee_period_quote),false) then 'FEE_BASIS_UNPROVED'")
  // the period read must still be an allowed period, and the other families keep their own proof
  expect(M).not.toContain('allowed_periods')
  expect(M).not.toMatch(/^\s*(drop|delete|truncate|update)\b/im)
})

test('COORD addition (D74 fees and English throughput): page text from the readings table, the tick budget a setting, each field its share', () => {
  expect(M).toContain("select t.output->>'text' printed from pipeline.reader_job_results t  -- v7.2 close")
  expect(M).toContain("and exists(select from pipeline.reader_job_items i where i.evidence_id=t.evidence_id and i.route=t.route")
  expect(M).toContain("i.result_reader_version=t.reader_version and i.fenced)")
  expect(M).toContain("cutoff timestamptz:=clock_timestamp()+make_interval(secs=>security.pipeline_num_v1('d74.fields_tick_seconds',15));")
  expect(M).toContain("('pipeline', 'd74.fields_tick_seconds', ")
  expect(M).toContain("continue when (case pair.fld when 'fees' then v_fee_n else v_eng_n end) >= v_per_field;")
  for (const md of ['1ec5e7e22f10c6114f4f563a1167f26c', 'c8c4e356d03c4bb6fe0ef3962d179f6d', 'cc46153649002f6bb66f7b23776e991a']) expect(M).toContain(`'${md}'`)
})
