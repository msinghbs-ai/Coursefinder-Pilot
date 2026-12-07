// Guards: E4 and D56 qualify entry and scholarship modules using current reviewed evidence, distinct cases, printed grades, award components and editions. A Layer 4 hold survives qualification.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const sql = fs.readFileSync('supabase/migrations/20261213127500_cf247_s1711_entry_scholarship_comparisons.sql', 'utf8')

test('each course policy and matrix admission is grounded in its own section or column', () => {
  for (const marker of ['security.engine_entry_passage_v1', 'cardinality(array_positions(headers,credential))=1', 'grades[array_position(headers,credential)]',
    "not (rule->'course_ids' ?", "c.expected->>'run_id' is not null and not security.engine_entry_column_v1", "run from pipeline.entry_matrix_runs where id=x.run_id"]) expect(sql).toContain(marker)
})

test('component and edition come from the returned page and preserve the recorded publication hold', () => {
  for (const marker of ["editions[1] !~ '^[0-9]{4}$'", 'component_label_regex', 'section_heading_regex', "o->>'title'", 'publication_hold_preserved',
    'security.scholarship_publishability_for_v1', "'held after hand-check'=any(g.missing)", "'hold','publish'"]) expect(sql).toContain(marker)
})

test('qualification counts each reviewed identity once, checks its canonical row and binds D56 to the current cohort', () => {
  for (const marker of ['select distinct on (provider_id,module,subject_key,evidence_id) all_cases.*', 'security.module_reference_hash_v1', 'A reviewed canonical row changed',
    'it.fenced', 'raw.stored_by_job=p_job', 'raw.reader_build=j.reader_build', 'security.reviewed_module_cohort_v1',
    'security.mapping_module_activate_service_v1']) expect(sql).toContain(marker)
})


test('submission and qualification include eligible admissions outside the draft and bind new receipts to D56', () => {
  expect(sql.match(/perform security\.module_comparison_prepare_v1\(p_provider,p_module\)/g)).toHaveLength(2)
  for (const proof of ['r.provider_id=m.provider_id and r.source_id=m.source_id',
    "r.content_hash=m.content_hash and r.state='done' and r.rows_admitted>0",
    "e.detail#>>'{evidence,sha256}'=a.content_hash", 'order by e.id desc limit 1',
    'from pipeline.module_comparison_admissions a where a.provider_id=p_provider and a.module=p_module'])
    expect(sql).toContain(proof)
})

test('fee registration parses retained bytes and checks the full configured scope against same-year fees', () => {
  const worker = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
  for (const marker of ['registerSource || retainedOnly ? ["stored_capture"]',  // s1801: retained work reads only the stored copy '(!t(body.storage_path) || body.codes !== undefined)',
    'p_config: reg[t(body.schedule)]', 'p_sha256: capture.content_hash, p_rows: parsed.rows.map']) expect(worker).toContain(marker)
  for (const marker of ["reg.state<>'active'", 'is distinct from p_config', "f.fee_year=reg.fee_year",
    'greatest(0.95,', 'y.years<1', 'abs(f.amount-b.amount*y.years)<=1', 'pg_advisory_xact_lock',
    "src.status<>'active'", "qual.qualification_status<>'qualified'"]) expect(sql).toContain(marker)
})
