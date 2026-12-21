// Guards: UNTETHER-01 phase 2, Untether-ConfigExtract (Platform Admin approval 19 Dec 2026 20:15; COORD-S1 release 89 item 1): the 14 C1 rule keys
// are entered from today's literals as drafts through the C6 route only, every literal accounted for at its live source, nothing written live.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { LEDGER, checkLedger } from '../../scripts/untether/config-extract-c1.mjs'

const SRC = fs.readFileSync('scripts/untether/config-extract-c1.mjs', 'utf8')

test('the ledger holds exactly the 14 C1 keys registered by s2075, each with a source', () => {
  const keys = LEDGER.map((e) => `${e.field}.${e.key}`).sort()
  expect(keys).toEqual(['all.day_ordinal_suffixes', 'all.month_abbreviations', 'all.month_names', 'fees.schedule_amount_footnote_patterns',
    'fees.schedule_amount_marker_patterns', 'fees.schedule_amount_unit_patterns', 'fees.schedule_bare_amount_patterns', 'fees.schedule_bare_amount_prefix',
    'fees.schedule_heading_audience_patterns', 'fees.schedule_heading_fee_patterns', 'fees.schedule_inline_amount_patterns', 'fees.schedule_period_heading_patterns',
    'fees.schedule_range_patterns', 'fees.schedule_table_end_patterns'])
  const reg = fs.readFileSync('supabase/migrations/20261217190700_cf247_s2075_c1_rule_keys.sql', 'utf8')
  for (const e of LEDGER) expect(reg).toContain(`('${e.field}', '${e.key}',`)
  for (const e of LEDGER) expect(Boolean(e.code?.length || e.db)).toBe(true)
})

test('every code literal is still at its live source (re-extract when this fails)', () => {
  expect(checkLedger()).toEqual([])
})

test('the drafts go only through the C6 route, never the live setter; the script writes nothing', () => {
  expect(SRC).toContain("select public.admin_reader_rule_drafts_v1('save',")
  expect(SRC).not.toMatch(/reader_rule_set_v[12]|reader_rule_apply_v[12]|insert into|update pipeline|delete from/i)
})
