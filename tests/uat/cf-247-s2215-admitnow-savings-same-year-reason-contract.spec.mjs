// Guards: CF-247 s2215 AdmitNow-SavingsRefresh, the same-year reason (COORD-S1 release 303 §2, go in release 304 §2; inside the approved name AdmitNow-SavingsRefresh, s2213): an award for one year on a course whose live yearly fee is for another year answers fee_not_found with reason code yearly_fee_not_same_year (both years named, no saving, no estimate), never fee_basis_not_yearly; only a basis outside the yearly family counts as another basis. No university value in code (RULE 0 §5 and §7).
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2215_admitnow_savings_same_year_reason.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228130_cf247_s2215_admitnow_savings_same_year_reason.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2215_admitnow_savings_same_year_reason.sql', 'utf8')
const prev = fs.readFileSync('supabase/migrations/20261217228110_cf247_s2213_admitnow_savings_refresh.sql', 'utf8')
const fnOf = (s) => s.split('AS $function$')[1].split('$function$;')[0]
const fn = fnOf(sql)
const YEARLY = "('annual','indicative_annual','current indicative annual international tuition')"

test('housekeeping header, md5 pre-check of the s2213 body, read-back; nothing dropped or temporary; G3 untouched; no catalogue value', () => {
  expect(sql).toMatch(/^-- Replaces: scholarship\.refresh_course_financial_calculation body \(s2213, functiondef md5 24767740, prosrc md5 68cd079a; same signature\)$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*247677409e0ebc3e4ee6b696717e92be[\s\S]*end \$pre\$/)
  expect(body).toMatch(/do \$rb\$[\s\S]*s2215 read-back[\s\S]*end \$rb\$/)
  const top = body.replace(/\$function\$[\s\S]*?\$function\$/g, '')
  expect(top).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column|constraint)\b|\btruncate\b|create\s+temp|create\s+trigger|insert\s+into/i)
  expect(body).not.toMatch(/create\s+temp/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\./i)  // RULE 0 §5
})

test('release 303 §2: a live yearly fee of another year gives the same-year reason before the basis branch; only a non-yearly basis is another basis', () => {
  const same = fn.indexOf(`and f.basis in ${YEARLY}\n         and f.amount > 0 and coalesce(f.status,'active') = 'active'\n       order by f.fee_year desc nulls last`)
  const code = fn.indexOf("v_status:='fee_not_found'; v_code:='yearly_fee_not_same_year';")
  const other = fn.indexOf(`and coalesce(f.basis,'') not in ${YEARLY}`)
  const basis = fn.indexOf("v_status:='not_applicable'; v_code:='fee_basis_not_yearly';")
  expect(same).toBeGreaterThan(-1)
  expect(code).toBeGreaterThan(same)
  expect(other).toBeGreaterThan(code)
  expect(basis).toBeGreaterThan(other)
  expect(fn).toContain("no saving is worked out from another year''s fee.'")
  expect(fn).toContain("coalesce(v_s.academic_year::text,'the award''s year')")
  expect(fn).toContain("coalesce(v_other.fee_year::text,'another year')")
  // the basis branch is reached only when the same-year reason was not given
  expect(fn).toMatch(/if v_status is not null then\n\s+null;[^\n]*\n\s+elsif v_other\.id is not null then\n\s+v_status:='not_applicable'; v_code:='fee_basis_not_yearly';/)
})

test('everything else in the body is s2213\'s: the lines outside the s2215 block are unchanged', () => {
  // multiset difference of lines: what s2215 adds, and that it removes nothing of s2213's
  const count = (ls) => ls.reduce((m, l) => m.set(l, (m.get(l) || 0) + 1), new Map())
  const a = count(fnOf(prev).split('\n')), b = count(fn.split('\n'))
  const removed = [...a].filter(([l, n]) => (b.get(l) || 0) < n).map(([l]) => l)
  const added = [...b].reduce((t, [l, n]) => t + Math.max(0, n - (a.get(l) || 0)), 0)
  expect(removed).toEqual([])
  expect(added).toBeLessThanOrEqual(16)
  for (const k of ['The award has several rates and none is assigned to this course; no saving is worked out.',
    'no saving is shown, and no estimate is made in its place.', "Estimated from the registered CRICOS course cost (Decision 247)",
    "'reason_code',v_code,'fee_seen_id',v_other.id,'fee_seen_basis',v_other.basis,'rule','s2213'"]) expect(fn).toContain(k)
})

test('rolled-back database test: release 303 §2 cases, rolled back', () => {
  for (const k of ['s2215 (A)', 's2215 (B)', 's2215 (C)', 's2215 (D)', 's2215 (E)', 'CF-DBTEST-PASSED s2215']) expect(dbt).toContain(k)
  expect(dbt).toContain("fc.metadata->>'reason_code' <> 'yearly_fee_not_same_year'")
  expect(dbt).toContain('f.fee_year < s.academic_year')
  expect(dbt).not.toMatch(/create\s+temp/i)
})
