// Guards: CF-247 s1537 (S1-Build, 2 Dec 2026, AER gridlock v3 priority 4c follow-up): a provider whose course pages are matched (a code or AER
// title identity) and read, with no provider-wide entry-requirements page, is course_pages_read, never "nothing stored"; no open no_source
// finding still says it needs D-A1; the admin AER report reads an hourly stored snapshot. Wording, classification and reporting only.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261211011000_cf247_s1537_aer_no_source_matched_pages.sql', 'utf8')

test('course_pages_read sits between weak_page_only and nothing_stored and is parked', () => {
  expect(SQL).toContain("'0f23fcba67f0b111b605e18965387b6d'")
  expect(SQL).toContain("when coalesce(bid.n_matched, 0) > 0 then 'course_pages_read'")
  expect(SQL).toContain("x.route in ('nothing_stored', 'course_pages_unconfirmed', 'source_page_host_shared', 'weak_page_only', 'course_pages_read'),")
  expect(SQL).toContain("raise exception 's1537: fragment % does not occur exactly once', i;")
})

test('no open no_source finding keeps the "needs D-A1" wording', () => {
  expect(SQL).toContain("and g.next_action = 'Phase E discovery waves from stored copies, ordered by course count (needs D-A1).'")
  expect(SQL).toContain("raise exception 's1537: an open no_source finding still says it needs D-A1';")
})

test('the admin AER report reads a stored snapshot (signed-in reads stop at 8 s)', () => {
  expect(SQL).toContain('create or replace function security.aer_gridlock_report_snapshot_v1()')
  expect(SQL).toContain("select * into v from pipeline.aer_gridlock_reports order by built_at desc, id desc limit 1;")
  expect(SQL).toContain("('aer-gridlock-report', 'worker_lane', 'aer-gridlock-report', 'select security.aer_gridlock_report_snapshot_v1()'")
  expect(SQL).toContain('comment on table pipeline.aer_gridlock_reports')
})

test('housekeeping', () => {
  expect(SQL).toMatch(/^-- Replaces: security\.aer_no_source_route_v1/m)
  expect(SQL).toMatch(/^-- Retires: nothing\./m)
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
