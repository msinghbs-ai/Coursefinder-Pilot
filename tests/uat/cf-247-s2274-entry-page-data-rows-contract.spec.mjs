// Guards: CF-247 s2274 Entry-CountryRowsFromPageData (COORD-S1 release 444 section 1): the entry marks a course page states in its own data become that course's country
// rows, behind every check of s2269. Source contract (no database); the rolled-back database proof is supabase/tests/s2274_entry_page_data_rows.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const f = fs.readdirSync('tests/fixtures/migration-parts/reader_build_20261230').find((x) => x.endsWith('_cf247_s2274_entry_page_data_rows.sql'))
const sql = fs.readFileSync(`tests/fixtures/migration-parts/reader_build_20261230/${f}`, 'utf8')
const base = fs.readFileSync(`tests/fixtures/migration-parts/reader_build_20261230/${fs.readdirSync('tests/fixtures/migration-parts/reader_build_20261230').find((x) => x.endsWith('_cf247_s2269_entry_country_rows.sql'))}`, 'utf8')
const dbt = fs.readFileSync('supabase/tests/s2274_entry_page_data_rows.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const part = (n) => { const i = body.indexOf(`create or replace function security.${n}(`); return i < 0 ? '' : body.slice(i, body.indexOf('$function$;', i)) }
const [rows, submit, codes, source] = ['entry_page_data_rows_v1', 'entry_page_data_submit_v1', 'entry_page_data_codes_v1', 'entry_page_data_source_v1'].map(part)

test('housekeeping: header lines, checks before and after, closed grants, nothing dropped or temporary, no catalogue value', () => {
  expect(rows && submit && codes && source).toBeTruthy()
  expect(sql).toMatch(/^-- Replaces: security\.entry_country_rows_rule_v1/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/s2274 pre-flight[\s\S]*s2274 read-back/)
  expect(body).toMatch(/revoke all on function [\s\S]*from public, anon, authenticated;/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|alter\s+table|create\s+table|cron\./i)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}|\b\d{6}[A-Z]\b|https?:\/\//i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_/)
})

test('every statement changed in place stands exactly once in s2269', () => {
  const edits = [...sql.matchAll(/\n  a := \$a\$([\s\S]*?)\$a\$;/g)].map((m) => m[1])
  expect(edits.length).toBeGreaterThan(5)
  for (const a of edits) expect(base.split(a).length - 1, a.slice(0, 80)).toBe(1)
})

test('the reading counts only when it is signed, proven, of the bound copy\'s own bytes and made with the present mapping', () => {
  expect(rows).toContain("x.route = 'entry_tables_v1' and x.status = 'ok' and x.evidence_sha256 = p_sha")
  expect(rows).toContain("o #>> '{result,mapping_version}' is distinct from v_map")
  expect(rows).toContain("m.mapping ->> 'shape' = 'json_rows'")
  for (const h of ['PAGE_DATA_NO_MAPPING', 'PAGE_DATA_NOT_READ', 'PAGE_DATA_NOT_PROVEN', 'PAGE_DATA_NO_ROW', 'NO_COUNTRY', 'NO_QUALIFICATION', 'BAND_ROW', 'TWO_MARKS_FOR_ONE_LABEL', 'SCALE_DIFFERS', 'MARK_OUT_OF_RANGE', 'MARK_NOT_IN_QUOTE', 'QUOTE_TOO_LONG'])
    expect(rows).toContain(`'${h}'`)
})

test('its rows join after the page checks, so identity, view, audience, lock and year still hold them', () => {
  const at = base.indexOf("when v_loc is null then 'NO_SIGNED_READING'")
  expect(at).toBeGreaterThan(-1)
  expect(base.indexOf('    course_id := r.rid; provider_id := r.pid;')).toBeGreaterThan(at)
  expect(sql).toContain("if v_reason is null and coalesce((security.entry_country_rows_rule_v1(v_keys -> 'aer.course_country_rows') ->> 'data')::boolean, false) then")
  expect(sql).toContain('marks are read from row lines or from data=json_rows, not both')
})

test('an answer of its own is found only by a code the course page alone prints, at one stored address of the university (release 445 §1)', () => {
  for (const h of ['OWN_CODE_NOT_PRINTED', 'OWN_CODE_AMBIGUOUS', 'OWN_CODE_OF_ANOTHER_COURSE', 'OWN_CODE_ON_TWO_COURSES', 'PAGE_DATA_NOT_STORED', 'DATA_ADDRESS_AMBIGUOUS', 'COPY_NOT_OWN_HOST']) expect(source).toContain(`'${h}'`)
  expect(source).toContain('a.entity_id = p_provider and a.source_url ~* v_rx')  // by university, never over the whole table (release 446 §2)
  expect(source).toContain("regexp_replace(v_code[1], '([^A-Za-z0-9])', '\\\\\\1', 'g')")  // the code is text in the address pattern
  // the codes come from the container's signed answers, never from the page (MANDATE-V743 section 2 rule 3), and only once every page asked about is read
  for (const f of [codes, source, rows]) expect(f).not.toMatch(/regexp_match|->> 'text'/)
  expect(codes).toContain("security.untether_course_country_rows_shape_v1(a.answer)")
  expect(source).toContain("'OWN_CODES_NOT_ALL_READ'")
  // the identity gate of s2269 is not touched
  expect(sql).not.toMatch(/a := \$a\$[^$]*IDENTITY_NOT_THIS_COURSE/)
})

test('the submit fetches nothing, writes no catalogue value and skips a copy already read', () => {
  expect(submit).toContain("raise exception 'service_role required'")
  expect(submit).toContain("'ALREADY_READ'")
  expect(submit).toContain("'action', 'dispatch', 'job_id', v_job, 'route', 'entry_tables_v1'")
  expect(submit).not.toMatch(/ondemand_page_capture|firecrawl|insert into catalogue|update catalogue/i)
  expect(dbt).toContain('CF-DBTEST-PASSED s2274')
})
