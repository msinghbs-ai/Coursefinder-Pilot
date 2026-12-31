// Guards: CF-247 s2362 Guide-OneRowByName (COORD-S1 release 648 section 1): one row of a university's own stored guide or table gives a named course its starts, or its study level's entry mark for one
// country. Off until the university's own rule is set; only signed readings of the document itself; only named courses; a day only from the approved calendar.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2362_guide_row_by_name.sql')), 'utf8')
const fn = (n) => { const a = MIG.indexOf(`create function security.${n}(`); expect(a, n).toBeGreaterThan(0); return MIG.slice(a, MIG.indexOf('$function$;', a)) }

test('one function changes in place, found once and checked before and after; the new keys hold no value', () => {
  expect(MIG).toContain('the place of the edit is not found once')
  expect((MIG.match(/<> '[0-9a-f]{32}'/g) || []).length).toBe(2)
  expect((MIG.match(/create or replace function/gi) || []).length).toBe(0)
  expect(MIG).toContain('a new key holds a value')
  expect(MIG).not.toMatch(/reader_rule_set_v[12]\(|insert into pipeline\.reader_rules\b/)
})

test('no university, address or code is written in the migration', () => {
  expect(MIG).not.toMatch(/https?:\/\/|\.edu|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-/)
  expect(MIG).not.toMatch(/nepal|india|charles|queensland|flinders/i)
})

test('only the document itself, on its own host, is read, and only from signed readings of its bytes', () => {
  const c = fn('guide_row_copy_v1')
  for (const s of ['GUIDE_COPY_IS_A_RENDERING', 'GUIDE_ADDRESS_AMBIGUOUS', 'COPY_NOT_OWN_HOST', 'DOMESTIC_VIEW_SELECTED', 'INTERNATIONAL_NOT_PRINTED', "r.route = 'page_text_v1'", 'r.evidence_sha256 = e.content_hash', 'page_text_complete_v1']) expect(c).toContain(s)
  const m = fn('guide_row_mark_proofs_v1')
  for (const s of ["t.route = 'entry_tables_v1'", "t.output -> 'proven' = 'true'::jsonb", 'LEVEL_NOT_PROVED', 'COURSE_OVERRIDE_FIRST', 'OTHER_LIVE_ROW']) expect(m).toContain(s)
})

test('a start: one row, one course, every month of the row, no footnote, one calendar date', () => {
  const p = fn('guide_row_start_proofs_v1')
  for (const s of ['ROW_NOT_ONE', 'CODE_NOT_ONCE_IN_GUIDE', 'TITLE_NOT_WHOLE', 'ROW_HOLDS_ANOTHER_CODE', 'START_LIST_NOT_WHOLE', 'START_HAS_A_NOTE', 'CALENDAR_HAS_NO_START', 'CALENDAR_HAS_MORE_STARTS', 'security.d74_rule_b_v1(', 'DIFFERENT_LIVE_START', 'WITHDRAWN_BEFORE', 'MANUAL_LOCK', 'AUDIENCE_NOT_OFFERED']) expect(p).toContain(s)
})

test('the edition is named for one reporting year and stands on the copy; a mark carries the document\'s own note, on both feeds (S1-Acceptance, 31 Dec 2026 19:25)', () => {
  const c = fn('guide_row_copy_v1'), ru = fn('guide_row_rule_v1')
  for (const s of ["(p_rule ->> 'year')::int is distinct from security.d74_reporting_year_v1()", 'GUIDE_EDITION_ANOTHER_YEAR', 'EDITION_NOT_PRINTED', 'NOTE_NOT_PRINTED_ONCE', 'NOTE_NOT_A_SENTENCE']) expect(c).toContain(s)
  for (const s of ['one edition line is needed', "p_part = 'mark' and v_note is null"]) expect(ru).toContain(s)
  const w = fn('admit_now_guide_rows_v1')
  for (const s of ["'note', k.detail ->> 'note'", '@.conditions.note == $n']) expect(w).toContain(s)
})

test('the writer: named courses, a reason, preview by default, one receipt a row, both feeds read back, a way back', () => {
  const w = fn('admit_now_guide_rows_v1')
  expect(w).toContain('p_preview boolean default true')
  for (const s of ['service_role required', 'name the courses', 'give the reason for the run', 'admit_now.entry_courses_per_call', 'mdg_governed_begin_v1', 'pg_advisory_xact_lock', 'intake_readback_v1', 'website_v3_course', 'zoho_v3_course', 'FEED_DOES_NOT_SHOW', 'PUBLISHER_BUSY']) expect(w).toContain(s)
  expect((w.match(/insert into pipeline\.admin_control_events/g) || []).length).toBe(2)
  expect(w).not.toMatch(/\bdelete from\b/i)
  const b = fn('guide_row_start_put_back_v1')
  for (const s of ['ROW_CHANGED_SINCE', "status = 'withdrawn'", "'guide_row_start_put_back'"]) expect(b).toContain(s)
  expect(MIG).toMatch(/revoke all on function security\.guide_row_rule_v1[\s\S]*from public, anon, authenticated;/)
})
