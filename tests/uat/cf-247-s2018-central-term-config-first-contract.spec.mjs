// Guards: CF-247 s2018 PC-V743-CONFIG-FIRST (Admin #3564; Engine-ReaderGateMaintenance): the central term deadline join reads its block heading, line and row order, label split and dates from configuration (central_term_layout, course_section_layout, intakes.date_formats, intakes.period_aliases); without them nothing is read; integrity checks stay in the engine
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const MIG = fs.readFileSync('supabase/migrations/20261217181600_cf247_s2018_central_term_config_first.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s2018: interpretation is configuration; fail closed without it', () => {
  expect(CODE).toContain("v_order is null or v_order not in ('term_date', 'date_term')")
  expect(CODE).toContain("lo is null or lo not in ('date_label', 'label_date')")
  expect(CODE).toContain("strpos(bh, '{term}') = 0")
  expect(CODE).toContain("security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null)")
  expect(CODE).toContain("security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null)")
  expect(CODE).toContain("when coalesce(v_cen->>'label_split', '') = '' then array[i.intake_label]")
  expect(CODE).not.toMatch(/x \|\| ', ' \|\| p_year|string_to_array\(i\.intake_label, '\/'\)|make_date\(/)
})

test('s2018: integrity stays in the engine; no catalogue values', () => {
  for (const r of ["'RETAINED_HASH_MISMATCH'", "'OFFICIAL_COURSE_BINDING_MISSING'", "'CENTRAL_TERM_MISMATCH'", "'DEADLINE_PAST_DISPLAY_UNVERIFIED'", "'MANUAL_LOCK'", "'contradiction'", "'identity_or_table'", "'different_start'"])
    expect(CODE).toContain(r)
  expect(CODE).toContain('where e.entity_id = p_provider and security.provider_page_host_v1')
  expect(CODE.replace(/'\["FMDD[^']*'|'16 Aug 2027'|'16 August 2027'|'31 February 2027'|date '2027-08-16'/g, '')).not.toMatch(/newcastle|\b\d{6}[0-9A-Z]\b|https?:\/\/|delete from|drop |cron\.schedule|insert into catalogue|Semester|Trimester/i)
})
