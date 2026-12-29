// Guards: CF-247 s2269 Entry-CountryRowsOnCoursePage (COORD-S1 release 439 section 4): a configured qualification label and its mark on a course's own bound page become one country entry row.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2269_entry_country_rows.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const f = fs.readdirSync('tests/fixtures/migration-parts/reader_build_20261230').find((x) => x.endsWith('_cf247_s2269_entry_country_rows.sql'))
const sql = fs.readFileSync(`tests/fixtures/migration-parts/reader_build_20261230/${f}`, 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2269_entry_country_rows.sql', 'utf8')
const part = (n) => { const i = body.indexOf(`create or replace function security.${n}(`); return i < 0 ? '' : body.slice(i, body.indexOf('$function$;', i)) }
const [rule, keys, shape, page, proofs, writer] = ['entry_country_rows_rule_v1', 'untether_course_country_rows_keys_v1', 'untether_course_country_rows_shape_v1', 'course_country_rows_page_v1', 'admit_now_country_rows_proofs_v1', 'admit_now_country_rows_v1'].map(part)

test('housekeeping: header lines, checks before and after, closed grants, nothing dropped or temporary, no catalogue value', () => {
  expect(rule && keys && shape && page && proofs && writer).toBeTruthy()
  expect(sql).toMatch(/^-- Replaces: security\.reader_rule_check_v1/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/s2269 pre-flight[\s\S]*s2269 read-back/)
  expect(body).toMatch(/revoke all on function [\s\S]*from public, anon, authenticated;/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|alter\s+table|create\s+table|cron\./i)
  for (const p of [rule, keys, shape, page, proofs, writer]) {
    expect(p).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-|\b\d{6}[A-Z]\b|https?:\/\//i)
    expect(p).not.toMatch(/\b(india|nepal|cbse|monash|queensland|curtin|certificate)\b/i)
  }
})

test('the database reads no page: it asks the container, takes only the signed answer on this text, course and rule, and checks each quote at its place', () => {
  expect(sql).not.toContain('entry_country_rows_locate_v1')
  for (const p of [keys, shape, page, proofs, writer]) expect(p).not.toMatch(/regexp_(match|matches|instr|substr|count|split|replace)|~\*|string_to_array/)  // no pattern over a page's words
  expect(proofs).toContain("a.operation = 'course_country_rows' and a.copy_digest = pg.ref ->> 'copy' and a.registration = pg.ref ->> 'registration' and a.rule_set_version = pg.ref ->> 'rules' and a.reader_build = v_build")
  for (const h of ['NO_SIGNED_READING', 'SIGNED_READING_NOT_ON_COPY', 'PAGE_TEXT_NOT_READ']) expect(proofs).toContain(`'${h}'`)
  expect(proofs).toContain("substr(pg.printed, (w ->> 'start')::int, (w ->> 'length')::int) is distinct from w ->> 'quote'")
  for (const f of ['version', 'field', 'cases', 'shape', 'reads_rows']) expect(sql).toContain(`('security.untether_op_${f}_v1(`)
})

test('the proofs: own site, exactly this course, international view and complete text on the copy\'s own bytes, then the live rows', () => {
  expect(proofs).toContain("security.provider_page_host_v1(r.pid, r.source_url) is distinct from 'own'")
  expect(proofs).toContain('security.course_identity_v2(r.pid, r.ev)')
  expect(proofs).toContain("f.evidence_sha256 = r.content_hash")
  expect(proofs).toContain("is distinct from 'true'::jsonb then v_reason := 'INTERNATIONAL_VIEW_NOT_PROVED'")
  expect(proofs).toContain('security.page_audience_outcome_v1(r.pid, r.ev)')
  expect(page).toContain('security.page_text_complete_v1(e.id, e.content_hash)')
  expect(page).toContain('r.evidence_sha256 = e.content_hash')
  for (const h of ['RULE_NOT_SET', 'MANUAL_LOCK', 'YEAR_NOT_CURRENT', 'COURSE_OVERRIDE_FIRST', 'OTHER_LIVE_ROW', 'ALREADY', 'DIFFERENT_LIVE_MARK', 'WITHDRAWN_BEFORE']) expect(proofs).toContain(`'${h}'`)
  expect(proofs).not.toMatch(/\b(insert into|update)\b/i)
})

test('the writer: preview by default, service role, one receipt for each row, publish and read back; the reverse is the existing route', () => {
  expect(writer).toContain('p_preview boolean default true')
  expect(writer).toContain("service_role required")
  expect(writer.match(/v_disp = 'ROW_VERIFIED' and not p_preview/g)).toHaveLength(2)
  // every proof is made behind the course's own lock
  expect(writer.indexOf('pg_advisory_xact_lock(')).toBeLessThan(writer.indexOf('admit_now_country_rows_proofs_v1(array[v_course])'))
  expect(writer).not.toContain('admit_now_country_rows_proofs_v1(p_courses)')
  expect(writer).toContain("'course_country_row_insert'")
  expect(writer).toContain("security.gdam_publish_v1(array[v_course], 'courses', 'entry')")
  expect(writer.match(/raise exception 'aer:CONSUMER_MISMATCH/g)).toHaveLength(2)
  expect(writer).toContain('@.qualification == $q && @.min_grade == $m && @.scale == $s')  // the mark itself, on both feeds
  expect(writer).toContain('public.zoho_v3_course(c.stable_key, c.country_code)')
  expect(writer).toContain('security.entry_matrix_row_withdraw_v1')
})

test('the database proof covers the holds, the write, the second run and the reverse, and ends rolled back', () => {
  for (const s of ['NO_SIGNED_READING', 'SIGNED_READING_NOT_ON_COPY', 'YEAR_NOT_PRINTED', 'svc_untether_op_answer_store_v1', '{feeds,zoho,showing}', 'no course verified', 'WITHDRAWN_BEFORE', 'entry_matrix_row_withdraw_v1', 'CF-DBTEST-PASSED s2269']) expect(dbt).toContain(s)
})
