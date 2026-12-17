// Guards: CF-247 s2012 Engine-FeeScheduleScopedQualification (Platform Admin approval by name, 18 Dec 2026 09:00; PC-V743-AU53-15/16): a scoped fee registration with nothing comparable inherits only the identical document's existing same-year-agreement qualification (same provider, address, year, evidence and full hash; whole-document parent; agreement at or above the unchanged threshold) and only with the reader's typed row provenance in one contiguous table block; the heading block never hides a conflicting audience or year
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'

const MIG = fs.readFileSync('supabase/migrations/20261217181200_cf247_s2012_fee_schedule_scoped_qualification.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const S = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const slice = (a, b) => S.slice(S.indexOf(a), S.indexOf(b)).replace(/export function/g, 'function')
const load = () => new Function('const CODE_CELL = /^\\d{6}[0-9A-Z]$/;\n' + transformSync(
  slice('export function documentAudienceLine', '// PR-B B1 (CF-247, COORD-20261209-020): the English language tables')
  + slice('// CF-247 s2012 Engine-FeeScheduleScopedQualification', '// s1602 (Platform Admin 4 Dec 10:51, item 3)'), { loader: 'ts' }).code
  + '\nreturn { retainedScheduleYearContext, tableBlockProvenance }')()
const aud = [/tuition fee tables\W+international enrolments/i], other = [/\bdomestic\b/i]
const sem = { fee_year: 2027, fee_period: 'semester' }

test('s2012: the heading block never hides a conflict printed above it (PC-V743-AU53-15 controls)', () => {
  const m = load()
  const top = 'Tuition fee tables - International enrolments'
  expect(m.retainedScheduleYearContext([top, 'International tuition tables', 'Domestic students', '2027 tuition fees per semester', '012345A | Course | $13,000'], sem, aud, other)).toBeNull()
  expect(m.retainedScheduleYearContext([top, 'International tuition tables', '2026', '2027 tuition fees per semester', '012345A | Course | $13,000'], sem, aud, other)).toBeNull()
  expect(m.retainedScheduleYearContext([top, 'Table 6: 2027 Study Abroad Tuition Fees', 'Fees are charged per semester', '012345A | Course | $13,000'], sem, aud, other)).not.toBeNull()
})

test('s2012: typed row provenance — one heading, rows after it, no other audience or year between', () => {
  const m = load()
  const rows = ['Tuition fee tables - International enrolments', 'Table 6: 2027 tuition fees per semester', '012345A | X | $13,000', 'Domestic students 2027', '067890B | Y | $9,000', 'Table 9: 2026 fees per semester', '054321C | Z | $8,000']
  const yc = m.retainedScheduleYearContext(rows, sem, aud, other)
  expect(m.tableBlockProvenance(rows, yc, ['012345A | X | $13,000'], 2027, other).ok).toBe(true)
  expect(m.tableBlockProvenance(rows, yc, ['067890B | Y | $9,000'], 2027, other).reason).toBe('OTHER_AUDIENCE_IN_BLOCK')
  expect(m.tableBlockProvenance(rows, yc, ['054321C | Z | $8,000'], 2027, []).reason).toBe('OTHER_YEAR_IN_BLOCK')
  expect(m.tableBlockProvenance(rows, null, ['012345A | X | $13,000'], 2027, other).reason).toBe('YEAR_CONTEXT_MISSING')
  expect(m.tableBlockProvenance([...rows, '012345A | X | $13,000'], yc, ['012345A | X | $13,000'], 2027, other).reason).toBe('ROW_LINE_NOT_UNIQUE')
  expect(S).toContain('reason: "FEE_SCHEDULE_ROW_PROVENANCE_UNPROVED"')
  expect(S).toContain('table_block: prov.table, table_block_proved: true')
})

test('s2012: the database inherits only the identical document qualification, fail closed', () => {
  for (const s of ["coalesce(cardinality(reg.codes), 0) = 0 then return null", "coalesce((p_preview->>'compared')::int, -1) <> 0",
    "x->'table_block_proved' is distinct from 'true'::jsonb", "(select count(distinct x->>'table_block') from jsonb_array_elements(p_rows) x) <> 1",
    "coalesce(cardinality(parent.codes), 0) > 0", "parent.url is distinct from reg.url or parent.fee_year is distinct from reg.fee_year",
    "m->>'evidence_id' is distinct from p_evidence::text or m->>'sha256' is distinct from p_sha256 or m->>'route' is distinct from 'same_year_agreement'",
    "coalesce((m->'preview'->>'agreement')::numeric, 0) < threshold", "greatest(0.95, security.pipeline_num_v1('mapping.activate_min_agree', 0.95))",
    "<> 'd1c8828bdd07f901ee36436e55762323' then", "v_route:='scoped_inherited_qualification';  -- CF-247 s2012", "- 'inherited_from')"]) expect(CODE).toContain(s)
  expect(CODE).not.toMatch(/\b\d{5,6}[A-Z]\b|https?:\/\/|delete from|drop |cron\.schedule|platform_toolset_settings/i)
})
