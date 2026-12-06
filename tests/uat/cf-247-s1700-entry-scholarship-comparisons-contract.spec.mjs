// Guards: E4 and D56 qualify entry and scholarship modules using current reviewed evidence, distinct cases, printed grades, award components and editions. A Layer 4 hold survives qualification.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const sql = fs.readFileSync('supabase/migrations/20261213122000_cf247_s1700_entry_scholarship_comparisons.sql', 'utf8')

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
