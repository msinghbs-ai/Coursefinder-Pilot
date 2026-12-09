// Guards: v7.2 PR-A A7 (PR-A approved by name by the Platform Admin 9 Dec 2026 17:45; G4, P10): D74 writer domains for the application closing date (course_intakes.application_deadline of the first reporting-year intake after it) and the course duration (courses duration_value and duration_unit from the university's own duration reader rules), with the D74 proof rules (retained hash, own bound page, quote on the stored page, date printed in the university's date formats), a pilot_write_v1 receipt per write and read-back; never changing a filled value; delivery and campus writers confirmed, not added.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261214012200_cf247_pra_a7_d74_deadline_duration_writers.sql', 'utf8')
const fn = (name) => {
  const start = migration.indexOf(`create or replace function ${name}(`)
  expect(start, name).toBeGreaterThan(-1)
  return migration.slice(start, migration.indexOf('$function$;', start))
}

test('writer domains: deadline and duration are D74 executors; delivery and campus name their existing writers', () => {
  expect(migration).toContain("('deadline', 'D74 application closing dates',")
  expect(migration).toContain("array['security.d74_deadline_batch_v1(uuid,uuid,integer,integer)']")
  expect(migration).toContain("array['security.d74_duration_batch_v1(uuid,uuid,integer,integer)']")
  expect(migration).toContain("array['security.enrich_apply_v1(bigint)', 'security.struct_det_promote_v1()']")
  expect(migration).toContain("'public.svc_layer1_apply_location_records(text,uuid,uuid,text,jsonb)'")
})

test('closing date proofs: the D74 proof rules, the reporting-year intake that starts first after it, never a filled row changed', () => {
  const p = fn('security.d74_deadline_proofs_v1')
  for (const r of ['RETAINED_HASH_MISMATCH', 'DOMESTIC_VIEW_SELECTED', 'OFFICIAL_COURSE_BINDING_MISSING', 'INTERNATIONAL_VIEW_UNPROVED', 'QUOTE_NOT_ON_PAGE',
    'DATE_NOT_IN_QUOTE', 'MANUAL_LOCK', 'NO_REPORTING_YEAR_INTAKE_AFTER_DEADLINE', 'DEADLINE_FOR_EARLIER_INTAKE', 'DEADLINE_TOO_FAR_BEFORE_START',
    'FIELD_ALREADY_FILLED', 'DEADLINE_CONFLICT']) expect(p).toContain(`'${r}'`)
  expect(p).toContain("security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null)")
  expect(p).toContain("security.pipeline_num_v1('d74.deadline_max_days_before_start', 180)")
  const b = fn('security.d74_deadline_batch_v1')
  expect(b).toContain('where i.id=item.intake_id and i.application_deadline is null;')
  expect(b).toContain("'table','catalogue.course_intakes','row_id',item.intake_id,'field','application_deadline'")
  expect(b).toContain("security.mdg_governed_begin_v1('d74:'||batch,course_ids,array['intakes'],null)")
})

test('duration proofs: only the university\'s own reader rules; a unit the catalogue already uses; one distinct value; never a filled row', () => {
  const p = fn('security.d74_duration_proofs_v1')
  expect(p).toContain("security.reader_rule_v1(p_provider, 'all', 'duration_patterns', null)")
  expect(p).toContain("security.reader_rule_v1(p_provider, 'all', 'duration_unit_words', null)")
  expect(p).toContain("when p.n > 1 then 'DURATION_AMBIGUOUS'")
  expect(p).toContain('not exists (select from catalogue.courses c where c.duration_unit = p.unit)')
  expect(p).toContain("c.duration_value is not null) then 'FIELD_ALREADY_FILLED'")
  const b = fn('security.d74_duration_batch_v1')
  expect(b).toContain('where c.id=item.course_id and c.duration_value is null;')
  expect(b).toContain("'table','catalogue.courses','row_id',item.course_id")
  expect(migration).toMatch(/\('all', 'duration_patterns', 'Duration patterns',/)
  expect(migration).toMatch(/\('all', 'duration_unit_words', 'Duration unit words',/)
})

test('receipts, dispositions, read-back and a catalogued dispatcher target; every number a setting; no catalogue value', () => {
  for (const b of ['security.d74_deadline_batch_v1', 'security.d74_duration_batch_v1']) {
    const s = fn(b)
    expect(s).toContain("'contract','pilot_write_v1','by','D74'")
    expect(s).toContain('insert into pipeline.d74_row_dispositions')
    expect(s).toContain('return security.d74_batch_readback_v1(batch);')
  }
  expect(fn('security.d74_extra_fields_tick_v1')).toContain("security.d74_validate_pending_v1(work.id, security.pipeline_num_v1('d74.extra_readbacks_per_batch', 20)::integer)")
  expect(migration).toContain("values('d74-verified-deadline-duration',null,'select security.d74_extra_fields_tick_v1()',")
  expect(migration).toContain("values('d74-verified-deadline-duration','Platform upkeep',")
  for (const k of ['d74.deadline_max_days_before_start', 'd74.extra_jobs_per_tick', 'd74.extra_rows_per_batch', 'd74.extra_readback_batches', 'd74.extra_readbacks_per_batch'])
    expect(migration).toContain(`('pipeline','${k}',`)
  expect(migration).not.toMatch(/https?:\/\//)
  expect(migration).not.toMatch(/\b(January|February|March|April|June|July|August|September|October|November|December)\b/)
  expect(migration).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
