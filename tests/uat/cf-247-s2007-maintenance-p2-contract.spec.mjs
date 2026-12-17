// Guards: CF-247 s2007 Engine-ReaderGateMaintenance part 2 (Platform Admin approval admin PR 3498; PC-V743-AU53-04 holds): the maintenance read routes and setters check the caller's role (service role, platform session or rank), never the definer's current_user; the status aggregates once per scope with no per-row function; academic_entry resolves to its entry module and rule layers include country and all-field rows; a schedule table heading naming another audience holds and a document audience line printing another year is refused
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217180900_cf247_s2007_maintenance_status_p2.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const ETL = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')

test('s2007: the caller is checked, not the function owner', () => {
  expect(CODE).toContain("select coalesce(auth.role(), '') = 'service_role' or session_user in ('postgres', 'supabase_admin')")
  expect(CODE).toContain('or coalesce(security.current_role_rank(), 0) >= p_min_rank')
  expect((CODE.match(/if not security\.maintenance_caller_ok_v1\(4\) then/g) || []).length).toBe(2)
  expect(CODE).toContain("a_new := $n$  if not security.maintenance_caller_ok_v1(5) then")
  expect(CODE).toContain("revoke all on function public.admin_reader_gate_maintenance_v1(text, uuid, text, integer) from public, anon;")
  for (const h of ['d4b4ac19a4b2945826e6b5cea1ef3ce4', '208422bb2665ba10647856c8de316ddc', '82ede375b38c04c221b632b30b96d584']) expect(MIG).toContain(`<> '${h}' then`)
})

test('s2007: one pass; lineage; country and all-field rules', () => {
  expect(CODE).not.toMatch(/cross join lateral security\.maintenance_failure_category_v1/)
  expect(CODE).toContain("left join pipeline.maintenance_failure_classes c1 on c1.match_kind = 'd74_reason'")
  expect(CODE).toContain("when 'academic_entry' then array['aer', 'entry', 'all']")
  expect(CODE).toContain("when 'academic_entry' then 'entry' end")
  expect(CODE).toContain("from pipeline.reader_rules_country rr where rr.state = 'active'")
  expect(CODE).not.toMatch(/\b\d{5}[A-Z]\b|https?:\/\/|delete from|drop |cron\.schedule/i)
})

test('s2007: heading audience precedence and conflicting years (behaviour)', async () => {
  const fn = ETL.slice(ETL.indexOf('export function documentAudienceLine'), ETL.indexOf('// PR-B B1 (CF-247, COORD-20261209-020): the English language tables'))
  const src = fn.replace(/export function/g, 'function')
    .replace(/\((rows): string\[\], (patterns): RegExp\[\]\): (string \| null|boolean)/g, '($1, $2)')
    .replace(/\(rows: string\[\], schedule: Pick<Schedule, "fee_year" \| "fee_period">, documentAudience: RegExp\[\] = \[\],\s*otherAudience: RegExp\[\] = \[\]\): string \| null/, '(rows, schedule, documentAudience = [], otherAudience = [])')
    .replace('(needAudience: boolean): string | null =>', '(needAudience) =>').replace('const yearsShown: readonly string[]', 'const yearsShown')
  const mod = await import('data:text/javascript,' + encodeURIComponent('const CODE_CELL = /^\\d{6}[0-9A-Z]$/;\n' + src + '\nexport { retainedScheduleYearContext }'))
  const aud = [/tuition fee tables\W+international enrolments/i], other = [/\bdomestic\b/i]
  const base = ['Tuition fee tables - International enrolments', '012345A | Course | $50,000']
  // a table naming another audience holds
  expect(mod.retainedScheduleYearContext([...base, 'Table 7: 2027 domestic tuition fees per semester', '012347C | X | $9,000'], { fee_year: 2027, fee_period: 'semester' }, aud, other)).toBeNull()
  // a document audience line printing another year is refused
  expect(mod.retainedScheduleYearContext(['Tuition fee tables 2026 - International enrolments', '012345A | Course | $50,000', 'Table 6: 2027 Study Abroad Tuition Fees', 'Fees are charged per semester'],
    { fee_year: 2027, fee_period: 'semester' }, aud, other)).toBeNull()
  // the genuine case still passes, and a heading stating its own audience is unchanged
  const ok = mod.retainedScheduleYearContext([...base, 'Table 6: 2027 Study Abroad Tuition Fees', 'Fees are charged per semester'], { fee_year: 2027, fee_period: 'semester' }, aud, other)
  expect(ok.split('\n')[0]).toBe('Tuition fee tables - International enrolments')
  const own = ['Table 2: 2027 international tuition fees per EFTSL (annual)']
  expect(mod.retainedScheduleYearContext(own, { fee_year: 2027, fee_period: 'year' }, aud, other)).toBe(own[0])
})
