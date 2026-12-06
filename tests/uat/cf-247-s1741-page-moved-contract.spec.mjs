// Guards: COORD-320 activates native page relinking only for exact, mapped and signed current-course evidence.
import { expect, test } from '@playwright/test'
import { readFileSync } from 'node:fs'

const migration = readFileSync(new URL('../../supabase/migrations/20261213147502_cf247_s1741_page_moved.sql', import.meta.url), 'utf8')

test('held pages require one current registration, the mapped URL and the signed international evidence', () => {
  for (const guard of ['NO_UNIQUE_REGISTERED_COURSE', 'EXACT_RETAINED_URL_NOT_MAPPED', 'DOMESTIC_COURSE_VIEW', 'CURRENT_EDITION_UNPROVED', 'CONFLICTING_READER_CRICOS', 'INTERNATIONAL_VIEW_UNPROVED']) {
    expect(migration).toContain(guard)
  }
  expect(migration).toContain("r.route='fields_v1' and r.evidence_sha256=p.content_hash")
})

test('the native writer validates a D57 receipt and the dispatcher enables the three registered steps', () => {
  expect(migration).toContain('security.coverage_apply_course_v1(j.course_id,ev.source_id,ev.id,j.candidate_url,j.sha256')
  expect(migration).toContain('security.pilot_write_validate_v1(event,0,true)')
  expect(migration).toContain("('course_code_filter','one_exact_course_code'),('course_relink','bound_url_verified')")
  expect(migration).toContain("raise exception 'B-2 registration incomplete'")
})
