// Guards: CF-247 s2000 (Platform Admin approval by name, 17 Dec 2026 23:13): Engine-FeeFirstYearBasisIntegrity (a stated first-year fee is first_year on the official, companion and database proof paths, never annual; live annual rows from a first-year quote are corrected through the canonical writer with a supersession record), Engine-FeeScheduleCohortCopyParity (the cohort pins the copy the step reads), Engine-FeeScheduleHeadingRules (a schedule's audience may be proved by the document's own title by configuration; year, fee word and period stay in the table's heading)
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217180400_cf247_s2000_fee_integrity.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const ETL = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')

test('s2000: guarded edits of the live bodies; wording is configuration; no catalogue value', () => {
  for (const h of ['d80ceed2e757167477c125352acdccb8', '3f418c79bd86863f6a8a54f10b32f6b9', '28822fbd6bdf1eec98567f8c0ac232d1']) expect(MIG).toContain(`<> '${h}' then`)
  expect(CODE).toContain("('fees', 'first_year_patterns',")
  expect(CODE).toContain("('fees', 'schedule_document_audience_patterns',")
  expect(CODE).toContain("security.reader_rule_v1(null, 'fees', 'first_year_patterns', null)")
  expect(CODE).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|first year fee|international enrolments|delete from|drop table|drop function|cron\.schedule/i)
})

test('s2000: a first-year quote is never a year on any proof path', () => {
  expect(CODE).toContain("case when security.d74_fee_first_year_v1(p_provider, f0.quote) then 'first_year' when f0.companion then '' else f0.fee_period_read end period_eff")
  expect(CODE).toContain("when not f.first_year and (f.ck->>'basis_proved')::boolean is distinct from true then 'FEE_BASIS_UNPROVED'")
  expect(CODE).toContain("when f.companion and not f.first_year then 'FEE_BASIS_UNPROVED'")
  expect((CODE.match(/and security\.d74_fee_first_year_v1\(p_provider, v\.quote\) then 'first_year' else v\.period end/g) || []).length).toBe(2)
})

test('s2000: the correction goes through the canonical writer, records the supersession, holds manual locks and is bounded', () => {
  expect(CODE).toContain('security.native_fee_admit_v1(jsonb_build_array(')
  expect(CODE).toContain("'period', 'first_year'")
  expect(CODE).toContain("insert into pipeline.field_supersessions")
  expect(CODE).toContain("security.pipeline_num_v1('d74.field_rows_per_batch', 40)")
  expect(CODE).toContain('pipeline.manual_locks l')
  expect(CODE).toContain('pg_try_advisory_xact_lock(security.course_fee_writer_key_v1(p_provider))')
  expect(CODE).toContain('security.mdg_governed_begin_v1(')
  expect(CODE).toContain('c0.evidence_sha256 = e.content_hash')
  expect(CODE).toContain('(c0.value->>\'amount\')::numeric = f.amount')
})

test('s2000: the cohort chooses and pins the step\'s copy', () => {
  expect(CODE).toContain("security.provider_page_host_v1(p.id,e.source_url)='own'")
  expect(CODE).toContain("jsonb_build_object('sha256',item.copy_sha)")
})

test('s2000: the document-title audience is configuration; the table heading still proves the year, fee word and period', () => {
  expect(ETL).toContain('await get("schedule_document_audience_patterns")')
  expect(ETL).toContain('export function documentAudienceProved(rows: string[], patterns: RegExp[]): boolean')
  expect(ETL).toContain('(/\\binternational\\b/i.test(candidate) || docAudience) && /\\b(tuition|fees?)\\b/i.test(candidate) && period.test(candidate)')
  expect(ETL).toContain('retainedScheduleYearContext(headingRows, sc, readRules.docAudience || [])')
  expect(ETL).not.toMatch(/international enrolments/i)
  const fx = fs.readFileSync('tests/fixtures/s2000/fee-integrity-sql-test.sql', 'utf8')
  for (let n = 1; n <= 7; n++) expect(fx).toContain(`'PASS ${n} `)
})
