// Guards: CF-247 s2269 Entry-CountryRowsOnCoursePage (COORD-S1 release 439 section 4): a configured qualification label and its mark on a course's own bound page become one country entry row.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2269_entry_country_rows.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const f = fs.readdirSync('supabase/migrations').find((x) => x.endsWith('_cf247_s2269_entry_country_rows.sql'))
const sql = fs.readFileSync(`supabase/migrations/${f}`, 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2269_entry_country_rows.sql', 'utf8')
const part = (n) => { const i = body.indexOf(`create or replace function security.${n}(`); return i < 0 ? '' : body.slice(i, body.indexOf('$function$;', i)) }
const [rule, locate, proofs, writer] = ['entry_country_rows_rule_v1', 'entry_country_rows_locate_v1', 'admit_now_country_rows_proofs_v1', 'admit_now_country_rows_v1'].map(part)

test('housekeeping: header lines, checks before and after, closed grants, nothing dropped or temporary, no catalogue value', () => {
  expect(rule && locate && proofs && writer).toBeTruthy()
  expect(sql).toMatch(/^-- Replaces: security\.reader_rule_check_v1/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/s2269 pre-flight[\s\S]*s2269 read-back/)
  expect(body).toMatch(/revoke all on function [\s\S]*from public, anon, authenticated;/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|alter\s+table|create\s+table|cron\./i)
  for (const p of [rule, locate, proofs, writer]) {
    expect(p).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-|\b\d{6}[A-Z]\b|https?:\/\//i)
    expect(p).not.toMatch(/\b(india|nepal|cbse|monash|queensland|curtin|certificate)\b/i)
  }
})

test('the locator holds two marks for one label, half a number, a wrong sign or scale, and a year not printed once', () => {
  expect(locate).toContain('immutable')
  for (const h of ['RULE_NOT_VALID', 'NO_TEXT', 'YEAR_NOT_PRINTED', 'YEAR_AMBIGUOUS', 'YEAR_NOT_READ', 'MARK_NOT_READ', 'MARK_CUT', 'SCALE_DIFFERS', 'MARK_OUT_OF_RANGE', 'QUOTE_TOO_LONG', 'LABEL_NOT_PRINTED', 'TWO_MARKS_FOR_ONE_LABEL'])
    expect(locate).toContain(`'${h}'`)
  expect(locate).toContain("regexp_count(ln[i], y, 1, 'i')") // every place on a line, not only the first
})

test('the proofs: own site, exactly this course, international view and complete text on the copy\'s own bytes, then the live rows', () => {
  expect(proofs).toContain("security.provider_page_host_v1(r.pid, r.source_url) is distinct from 'own'")
  expect(proofs).toContain('security.course_identity_v2(r.pid, r.ev)')
  expect(proofs).toContain("f.evidence_sha256 = r.content_hash")
  expect(proofs).toContain("is distinct from 'true'::jsonb then v_reason := 'INTERNATIONAL_VIEW_NOT_PROVED'")
  expect(proofs).toContain('security.page_audience_outcome_v1(r.pid, r.ev)')
  expect(proofs).toContain('security.page_text_complete_v1(r.ev, r.content_hash)')
  for (const h of ['RULE_NOT_SET', 'MANUAL_LOCK', 'YEAR_NOT_CURRENT', 'COURSE_OVERRIDE_FIRST', 'OTHER_LIVE_ROW', 'ALREADY', 'DIFFERENT_LIVE_MARK', 'WITHDRAWN_FROM_THIS_COPY']) expect(proofs).toContain(`'${h}'`)
  expect(proofs).not.toMatch(/\b(insert into|update)\b/i)
})

test('the writer: preview by default, service role, one receipt for each row, publish and read back; the reverse is the existing route', () => {
  expect(writer).toContain('p_preview boolean default true')
  expect(writer).toContain("service_role required")
  expect(writer).toContain("v_disp = 'ROW_VERIFIED' and not p_preview")
  expect(writer).toContain("'course_country_row_insert'")
  expect(writer).toContain("security.gdam_publish_v1(v_done, 'courses', 'entry')")
  expect(writer).toContain('aer:CONSUMER_MISMATCH')
  expect(writer).toContain('security.entry_matrix_row_withdraw_v1')
})

test('the database proof covers the holds, the write, the second run and the reverse, and ends rolled back', () => {
  for (const s of ['MARK_CUT', 'TWO_MARKS_FOR_ONE_LABEL', 'YEAR_AMBIGUOUS', 'note aside', 'no course verified', 'WITHDRAWN_FROM_THIS_COPY', 'entry_matrix_row_withdraw_v1', 'CF-DBTEST-PASSED s2269']) expect(dbt).toContain(s)
})
