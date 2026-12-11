// Guards: the engine role, field contracts, relationships and gap requests to UniFinder (Platform Admin approval by name 11 Dec 2026 19:28; section text claude/engine-role-2026-12-11.md): contracts and asks are global configuration rows, every new, changed or same value is checked, held / no page / broken contracts open a request saying what to bring, a later find or absent on page closes it; no write is refused yet and no D74 function changes
// CF-247 s1904. supabase/migrations/20261215140000_cf247_s1904_field_contracts_gap_requests.sql, src/FieldCheckReport.jsx
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261215140000_cf247_s1904_field_contracts_gap_requests.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')
const fn = (name) => { const s = sql(); const i = s.indexOf(`create or replace function ${name}(`); return s.slice(i, s.indexOf('\n$$;', i)) }

test('approval quoted, housekeeping lines, nothing dropped, no address, no consumer or job object, no D74 function touched', () => {
  const s = sql()
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026')
  expect(s).toContain('claude/engine-role-2026-12-11.md')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate)\b/i)
  expect(s).not.toMatch(/https?:\/\//)
  expect(s).not.toMatch(/cron\.|website_v2_|website_edge_|zoho_edge_|website_api_v2_/)
  expect(s).not.toMatch(/function security\.d74_/)
  for (const t of ['ref.fee_periods', 'pipeline.field_contracts', 'pipeline.field_gap_asks', 'pipeline.field_gap_requests']) expect(s).toContain(`comment on table ${t} is '`)
  expect(s).toContain("'security.field_check_report_v1(timestamptz,text)'::regprocedure) <> 'ce9c40d1323716e2255e6c1600ae0782'")
})

test('contracts are rows with generic rules; the fee periods come from the catalogue, not a typed list', () => {
  const s = sql()
  expect(s).toContain("check (rule in ('number_range', 'ref_member', 'year_equals', 'date_in_year', 'scale_range', 'required', 'course_bound'))")
  expect(s).toContain('select distinct f.basis, replace(f.basis')
  for (const r of ["('fees', 'currency_code', 'ref_member'", "('fees', 'basis', 'ref_member'", "('fees', 'fee_year', 'year_equals'", "('intakes', 'start_date', 'date_in_year'", "('english', 'overall_score', 'scale_range'"]) expect(s).toContain(r)
  const c = fn('security.field_contract_check_v1')
  expect(c).toContain("'CONTRACT_' || upper(c.rule)")
  expect(c).toContain('from pipeline.field_contracts where field = p_field and active')
  expect(c).toContain('a test with no scale in the reference table is not checked')
})

test('gap requests open on held, no page or a broken contract, say what to bring, and close on a later find or absent on page', () => {
  const s = sql()
  expect(s).toContain("('TARGET_YEAR_UNPROVED', 'the line on the page that names the year'")
  expect(s).toContain("('%', 'look at the reason', 1000)")
  const t = fn('security.field_gap_followup_tg_v1')
  expect(t).toContain("c.outcome in ('held', 'no_page') or cardinality(coalesce(c.breaches, '{}')) > 0")
  expect(t).toContain("c.outcome = 'absent_on_page' or (c.outcome in ('new', 'changed', 'same')")
  expect(t).toContain('exception when others then')
  expect(s).toMatch(/create or replace trigger field_gap_followup_ins after insert on pipeline\.field_check_ledger/)
  expect(s).toMatch(/create or replace trigger field_gap_followup_upd after update on pipeline\.field_check_ledger/)
  expect(fn('security.field_gap_requests_v1')).toContain("g.state = 'open'")
  expect(s).toContain('S1904_SELFTEST_ROLLBACK')
})

test('the Field checks report shows open requests and contract breaches per university', () => {
  expect(fn('security.field_check_report_v1')).toContain("'open_requests', coalesce(g.open_requests, 0), 'contract_breaches', coalesce(g.contract_breaches, 0)")
  const ui = fs.readFileSync('src/FieldCheckReport.jsx', 'utf8')
  expect(ui).toContain("['open_requests','Open requests']")
  expect(ui).toContain("['contract_breaches','Contract breaches']")
  expect(fs.readFileSync('src/guide/platformGuide.js', 'utf8')).toContain('Open requests (CF-247 s1904)')
})
