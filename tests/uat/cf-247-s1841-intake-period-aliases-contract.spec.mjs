// Guards: CF-247 s1841 (COORD-20261208-451, -453; Intake Rule B, Charter 4): a provider reader rule intakes.period_aliases ("page phrase=calendar label", exact, both ways, empty by default) lets Rule B accept a period printed as its alias (UWA "Beginning of year" for Semester 1) and find the start in the approved calendar under its alias (Federation "semester one"); the year still comes from the approved calendar and the date from Rule B; a malformed pair is refused
// CF-247 s1841. supabase/migrations/20261213290800_cf247_s1841_intake_period_aliases.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213290800_cf247_s1841_intake_period_aliases.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('the rule is a reader rule, empty by default, shown on Settings; a pair must be "page phrase=calendar label"', () => {
  expect(M).toMatch(/^-- Replaces: security\.d74_rule_b_v1 as live on 8 Dec 2026 \(prosrc md5 407c63081fff18398319bb0b2300a0eb\);$/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).toContain("('intakes', 'period_aliases', 'Intake period phrases and their calendar labels',")
  expect(body).toContain("'text_list', null, 0, 'pairs', 'security.d74_rule_b_v1', true, 25, 'CF-247 s1841')")
  expect(body).toContain("select 'global', null, 'intakes', 'period_aliases', '[]'::jsonb,")
  expect(body).toContain("insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)")
  expect(body).toContain(`raise exception '%.%: % must be written "page phrase=calendar label"', p_field, p_key, x using errcode = '22023'; end if;`)
  expect(body).toContain("<> '4d70a8d38e7acb4ab75045d100b052b5' then")
  expect(body).toContain("raise exception 's1841 read-back: a pair without \"=\" was accepted';")
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
})

test('Rule B accepts a period printed as its alias and finds the start under the period or its alias; the date and year checks are unchanged', () => {
  expect(body).toContain("<> '407c63081fff18398319bb0b2300a0eb' then")
  expect(body).toContain("select case when a.p = v_period then a.c when a.c = v_period then a.p end")
  expect(body).toContain("security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', '[]'::jsonb)")
  expect(body).toContain("if not v_printed and not v_month and cardinality(v_labels) > 1 then")
  expect(body).toContain("else cal.per = any (v_labels) end)  -- s1841: the period or its alias")
  expect(body).toContain("(v_period = '' or cal.per = any (v_labels))")
  expect(body).not.toMatch(/RULE_B_DATE_CONFLICT|RULE_B_AMBIGUOUS_START/)
})
