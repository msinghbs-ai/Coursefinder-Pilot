// Guards: COORD-S1 release 115b (Platform Admin 21 Dec 2026 21:41, "fees in course page needs to be validated woth pdf"; P0 per release 125; Engine-ReaderGateMaintenance):
// a course-page fee printed with no year is read only with fee.year_from_schedule and takes its year only from the university's registered fee list
// (reader rule fees.page_fee_validated_by_schedule); otherwise it is held, never written.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217200100_cf247_s2151_page_fee_schedule_year.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2151_page_fee_schedule_year.sql', 'utf8')
const R = fs.readFileSync('supabase/functions/coverage-sweep/ondemand.ts', 'utf8')

test('reader: only with fee.year_from_schedule, the pattern runs once, names no year, and the block prints no other year', () => {
  const fn = R.slice(R.indexOf('export function readFeeScheduleYear('), R.indexOf('// s1588 (SS-Pilot B2): the part of the stored markup'))
  expect(fn).toContain('if (!p || !m.fee?.year_from_schedule) return { status: "no_fee_pattern" }')
  expect(fn).toContain('return { status: "bad_pattern" }  // a year-anchored pattern is patterns.fee')
  expect(fn).toContain('const r = re.exec(text)')
  expect(fn).not.toMatch(/text\.slice\(r\.index\)|readFeeScheduleYear\(text\.slice/)
  expect(fn).toContain('return { status: "year_conflict" }')
  expect(fn).toContain('year_basis: "fee_schedule"')
  expect(R).toContain('} else if (!hasFee && m.fee?.year_from_schedule) {')
})

test('database: the rule key, the year check and the reason are configuration-driven; no university, list, amount or year in the migration', () => {
  expect(code).toContain("'fees', 'page_fee_validated_by_schedule'")
  expect(code).toContain("security.reader_rule_v1(p_provider, 'fees', 'page_fee_validated_by_schedule', null)")
  expect(code).toContain("'PAGE_FEE_NOT_IN_YEAR_LIST'")
  expect(code).toContain("r.state = 'active' and r.fee_year = p_year and not coalesce(r.capture_only, false)")
  expect(code).toContain("f.amount = p_amount")
  expect(code).not.toMatch(/wsu_|00917K|westernsydney|40061|\b2027\b/i)
})

test('writer and D74: a fee_schedule reading is admitted only when the list proves it; both evidence ids kept; edits against the definitions read', () => {
  expect(code).toContain("'2808dc41a3806a27dbef6a31c5740eb1'")
  expect(code).toContain("'6d2fc78453c8a314e332418573273c53'")
  expect(code).toContain("'93ba7601c3aacdb145c049322365d282'")
  expect(code).toContain("filter (where not k.sy or coalesce((k.ck->>'ok')::boolean, false))")
  expect(code).toContain('insert into pipeline.fee_page_year_proofs as p (fee_id, course_id, fee_year, amount, page_evidence_id, schedule_key, schedule_evidence_id, job_id)')
  expect(code).toContain("'indicative: the course page prints no year; year '")
  expect(code).toContain("when f.fee->>'year_basis' = 'fee_schedule' and not coalesce((security.fee_page_schedule_year_v1(p_provider,f.course_id,p_year,f.amount)->>'ok')::boolean,false)")
  expect(code).toContain("'fee.year_from_schedule needs patterns.fee_page_year naming no year (release 115b)'")
})

test('the rolled-back test proves no rule, the six courses, the held amount, the course in the list and D74', () => {
  for (const k of ["'(1) not 7 held TARGET_YEAR_UNPROVED: %'", "'(2) % of 6 written: %'", "'(2) 121432C not held PAGE_FEE_NOT_IN_YEAR_LIST: %'",
    "'(3) not held FIELD_ALREADY_FILLED: %'", "'(4) D74 held a fee list reading TARGET_YEAR_UNPROVED: %'", "'(4) D74 did not hold 121432C PAGE_FEE_NOT_IN_YEAR_LIST: %'", "raise exception 'CF-DBTEST-PASSED s2151"]) expect(DBT).toContain(k)
})

test('nothing dropped or deleted, no consumer API, Decision 260 lines, new table commented', () => {
  const outside = code.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/\$e\$[\s\S]*?\$e\$/g, '').replace(/\$rb\$[\s\S]*?\$rb\$/g, '').replace(/\$pre\$[\s\S]*?\$pre\$/g, '')
  expect(outside).not.toMatch(/^\s*(drop|delete|truncate|update)\b/im)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  expect(code).toContain('comment on table pipeline.fee_page_year_proofs is')
})
