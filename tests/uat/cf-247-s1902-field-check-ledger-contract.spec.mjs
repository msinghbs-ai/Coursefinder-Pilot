// Guards: the field check ledger (Platform Admin approval 11 Dec 2026 20:18, item 6 of lane S1-Build-Admission under the 19:28 engine-role approval: one row per course, field and year written on every check by D74, the validator, Layer 4 and the reader; outcome New, Changed, Same, Absent on page, Held with reason, No page; D74 re-confirmations move last checked; the reader records "no target-year value on this page" per field; global, beside the data, consumer API untouched; a report per university on the Admin screen)
// CF-247 s1902. supabase/migrations/20261215120000_cf247_s1902_field_check_ledger.sql, supabase/functions/coverage-sweep/ondemand.ts, src/FieldCheckReport.jsx
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const MIG = 'supabase/migrations/20261215120000_cf247_s1902_field_check_ledger.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')
const fn = (name) => { const s = sql(); const i = s.indexOf(`create or replace function ${name}(`); return s.slice(i, s.indexOf('\n$$;', i)) }
const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)

test('approval quoted, housekeeping lines, nothing dropped, no catalogue value, no consumer or job object, D74 keys untouched', () => {
  const s = sql()
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026')
  expect(s).toContain('"build a field check ledger as part of item 6')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate)\b/i)
  expect(s).not.toMatch(/https?:\/\//)                                       // RULE 0.5: no address in code
  expect(s).not.toMatch(/cron\.|website_v2_|website_edge_|zoho_edge_|website_api_v2_|\bapi\.[a-z_]/)   // G1, G3
  expect(s).not.toMatch(/function security\.d74_/)                           // the D74 build and judgement keys stay as they are
  for (const t of ['field_check_fields', 'field_check_ledger', 'field_check_ledger_errors']) {
    expect(s).toContain(`comment on table pipeline.${t} is`)
    expect(s).toContain(`alter table pipeline.${t} enable row level security`)
  }
})

test('one row per course, field and year, with the six outcomes, value before and after, and who changed it', () => {
  const s = sql()
  expect(s).toContain('primary key (course_id, field, reporting_year)')
  expect(s).toContain("check (outcome in ('new', 'changed', 'same', 'absent_on_page', 'held', 'no_page'))")
  expect(s).toContain("check (changed_by in ('engine', 'validator', 'layer4'))")
  for (const c of ['last_checked_at timestamptz', 'evidence_id uuid', 'held_reasons text[]', 'value_before jsonb', 'value_after jsonb']) expect(s).toContain(c)
  const a = fn('security.field_check_apply_v1')
  expect(a).toContain("case when l.value_after is null then 'new' when l.value_after = excluded.value_after then 'same' else 'changed' end")
  expect(a).toContain('value_before = l.value_after')
  expect(a).toContain('checks = l.checks + 1')
  expect(a).toContain('order by g.course_id, g.field, g.reporting_year')     // one lock order
})

test('every check writes it: D74 (re-confirmation = same, last checked moves), validator, Layer 4 and the reader, never stopping the check', () => {
  const s = sql()
  for (const t of ['d74_row_dispositions', 'pilot_write_outcomes', 'layer4_decisions', 'reader_job_results']) expect(s).toMatch(new RegExp(`create or replace trigger field_check_[a-z0-9]+ after insert[^;]*on pipeline\\.${t}`))
  const d = fn('security.field_check_d74_tg_v1')
  expect(d).toContain("when 'FIELD_ALREADY_FILLED' then 'same'")
  expect(d).toContain("when 'OFFICIAL_COURSE_BINDING_MISSING' then 'no_page' else 'held'")
  expect(fn('security.field_check_validator_tg_v1')).toContain("''VALIDATOR_'' || upper(")
  expect(fn('security.field_check_validator_tg_v1')).toContain('security.field_check_touch_v1(')
  expect(fn('security.field_check_layer4_tg_v1')).toContain("'LAYER4_' || upper(n.action)")
  expect(fn('security.field_check_reader_tg_v1')).toContain("'outcome', 'absent_on_page'")
  for (const f of ['security.field_check_d74_tg_v1', 'security.field_check_validator_tg_v1', 'security.field_check_layer4_tg_v1', 'security.field_check_reader_tg_v1']) {
    expect(fn(f)).toContain('exception when others then')
    expect(fn(f)).toContain('security.field_check_error_v1(')
  }
  // field names line up through a global table: no university rows
  expect(s).not.toMatch(/insert into pipeline\.field_check_fields[^;]*provider/i)
})

test('the reader records absent on page only when nothing was read and the target year is printed nowhere', () => {
  const m = { patterns: { fee: 'International fee {year}: A\\$([0-9,]+)', intake: '(Semester [12]) {year}' } }
  const old = od.readFields('International fee 2026: A$30,000 per year. Semester 1 2026', m, 2027, null, '')
  expect(old.year_presence).toEqual({ target_year: 2027, fee_years: [2026], intake_years: [2026], fees_absent: true, intakes_absent: true })
  const cur = od.readFields('International fee 2027: A$30,000 per year. Semester 1 2027', m, 2027, null, '')
  expect(cur.year_presence).toMatchObject({ fees_absent: false, intakes_absent: false })
  const printedNotRead = od.yearPresence('Tuition 2027 is shown in the table', 'Tuition 2027 is shown in the table', 2027, true, 'no_match', 'no_match', false)
  expect(printedNotRead).toMatchObject({ fees_absent: false, intakes_absent: false })   // printed but not read: held (engine), never absent
  expect(od.yearPresence('2026 only', '2026 only', 2027, false, 'no_match', 'no_match', false)).toMatchObject({ fees_absent: false, intakes_absent: false })  // view unproven
  expect(od.yearPresence('Starts February', 'Starts February', 2027, true, 'no_match', 'no_match', true).intakes_absent).toBe(false)  // month-only: a calendar may date it
  expect(od.yearPresence('x', 'x', 2027, true, 'not_international_view', 'bad_pattern', false)).toMatchObject({ fees_absent: false, intakes_absent: false })
})

test('the report per university, its window a setting (G2), and the Admin fold on Layer 2/3 > Universities', () => {
  const s = sql()
  expect(s).toContain("'field_check.report_window_hours', 'Field checks: report window'")
  const r = fn('security.field_check_report_v1')
  for (const k of ["'checked'", "'new'", "'changed'", "'same'", "'absent'", "'held'", "'no_page'", "'last_checked'"]) expect(r).toContain(k)
  expect(fn('public.admin_field_check_report_v1')).toContain('v_rank < 3')
  const ui = fs.readFileSync('src/FieldCheckReport.jsx', 'utf8')
  expect(ui).toContain("supabase.rpc('admin_field_check_report_v1'")
  for (const l of ['Checked', 'New', 'Changed', 'Same', 'Absent on page', 'Held', 'No page']) expect(ui).toContain(`'${l}'`)
  const main = fs.readFileSync('src/mature-main.jsx', 'utf8')
  expect(main).toContain('data="uni-field-checks"')
  expect(fs.readFileSync('src/guide/platformGuide.js', 'utf8')).toContain('Field checks (11 Dec 2026, CF-247 s1902')
})
