// Guards: CF-247 PR-C C4 (COORD-20261209-023 and -025; PR-C approved by name 9 Dec 2026 17:45; D6, PA-017): the yearly rollover runbook is the template country.rollover (rollover_links, rollover_calendars, rollover_fee_lists, report), started once a year from a schedule row's start date; each stage uses an existing route or lists what is missing for configuration.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const m = fs.readFileSync('supabase/migrations/20261214030200_cf247_prc_c3_c4_country_runs.sql', 'utf8')
const stage = m.slice(m.indexOf('create or replace function security.country_stage_v1'), m.indexOf('revoke all on function security.country_stage_v1'))
const tick = m.slice(m.indexOf('create or replace function security.country_run_tick_v1'), m.indexOf('revoke all on function security.country_run_tick_v1'))

test('country.rollover is template rows with the three rollover stage kinds', () => {
  expect(m).toContain("('country.rollover', 1, 'country', 'active', null,")
  expect(m).toContain("('country.rollover', 1, 1, 'rollover_links'), ('country.rollover', 1, 2, 'rollover_calendars'), ('country.rollover', 1, 3, 'rollover_fee_lists'), ('country.rollover', 1, 4, 'report')")
})

test('rollover_links runs the existing $0 link rule and is done when nothing is sent or in flight', () => {
  expect(stage).toContain('a := security.link_rollover_tick_v1();')
  expect(stage).toContain("not exists (select 1 from pipeline.link_rollover_requests x where x.status = 'sent')")
})

test('calendars and fee lists list providers missing the reporting year, from data; the year is a setting', () => {
  expect(stage).toContain("security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)")
  expect(stage).toContain("d.verdict = 'approved'")
  expect(stage).toContain('d.edition_year = v_year and d.withdrawn_at is null')
  expect(stage).toContain('g.fee_year = v_year and g.state = \'active\' and not g.capture_only')
  expect(stage).toContain("security.pipeline_num_v1('country.held_list_max', 200)")
  expect(stage).not.toMatch(/\b20[2-9][0-9]\b/)
})

test('an annual schedule starts once per calendar year from its own start date (Melbourne time)', () => {
  expect(tick).toContain("v_today date := (now() at time zone 'Australia/Melbourne')::date")
  expect(tick).toContain('if s.start_month is not null then')
  expect(tick).toContain("date_trunc('year', v_today)::date")
  expect(m).toContain('check ((start_month is null) = (start_day is null))')
})
