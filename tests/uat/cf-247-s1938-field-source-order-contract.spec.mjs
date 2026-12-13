// Guards: the gap controller tries each field's sources in the order held as configuration (pipeline.field_source_order: fee list, stored course page, approved calendar, fresh capture), with no university value and no D74 build-key move (Engine-SourceOrder, Platform Admin approval by name 12 Dec 2026 09:22)
// CF-247 s1938. supabase/migrations/20261216220000_cf247_s1938_field_source_order.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216220000_cf247_s1938_field_source_order.sql', 'utf8')

test('the order is a global configuration table with a checked list of sources', () => {
  expect(s).toContain('create table if not exists pipeline.field_source_order')
  expect(s).toContain("check (source in ('fee_list', 'stored_page', 'approved_calendar', 'fresh_capture'))")
  expect(s).toContain('comment on table pipeline.field_source_order')
  expect(s).not.toMatch(/provider_id\s+uuid/)
})

test('switch and wait are settings (G2) and the live decision function is md5-checked', () => {
  expect(s).toContain("'gap.source_order_on'")
  expect(s).toContain("'gap.fee_list_wait_hours'")
  expect(s).toContain("security.pipeline_num_v1('gap.fee_list_wait_hours', 24)")
  expect(s).toContain("<> '9e3092085068d1e2839b996729f24b86'")
  expect(s).toContain('was not found exactly once')
})

test('the decision follows the pick, keeps its first checks, and moves no D74 build key', () => {
  expect(s).toContain('security.gap_source_pick_v1(p_course, f.field, p_year, v_provider, p_lists')
  expect(s).toContain("v_action := 'fee_list_wait'")
  expect(s).toContain("v_action := 'calendar_decision'")
  expect(s).toContain('pipeline.course_page_cycle_state cs where cs.course_id = p_course and cs.link_url = v_link.url')
  expect(s).not.toMatch(/function\s+security\.d74_/i)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
})
