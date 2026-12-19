// Guards: CF-247 s2068 provider-scoped mapping.schedule_only_min_rows (Platform Admin, approved by name 19 Dec 2026; admin #3832, P0 PC-V743-AU53-34 item 2):
// a university's own reader rule fees.schedule_only_min_rows (provider scope, 1 to 10) replaces the global minimum for that university only; the global
// setting (5) is unchanged; both schedule-only reads use it; Rule 0 (no university or value in code).
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217190200_cf247_s2068_schedule_only_min_rows_provider.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2068_schedule_only_min_rows_provider.sql', 'utf8')

test('the minimum is read from the provider scope only, bounded, else the global setting', () => {
  const f = MIG.slice(MIG.indexOf('create or replace function security.schedule_only_min_rows_v1('), MIG.indexOf('$f$;'))
  expect(f).toContain("r.scope = 'provider' and r.provider_id = p_provider and r.field = 'fees' and r.rule_key = 'schedule_only_min_rows' and r.state = 'active'")
  expect(f).toContain("~ '^(10|[1-9])$'")
  expect(f).toContain("security.pipeline_num_v1('mapping.schedule_only_min_rows', 5)::int")
  expect(f).not.toMatch(/scope = 'global'|reader_rule_country_v1|reader_rule_v1\(/)
})

test('both schedule-only reads use it through guarded edits; the key is registered without a screen change', () => {
  expect(MIG).toContain("if md5(d) <> '092082fea20ea17524296ed4d15950af' then raise exception")
  expect(MIG).toContain("if md5(d) <> '3d69f5b4f6c758180612f37e63eaedba' then raise exception")
  expect(MIG).toContain('route anchors not found twice')
  expect(MIG).toContain("'enum', '[\"1\",\"2\",\"3\",\"4\",\"5\",\"6\",\"7\",\"8\",\"9\",\"10\"]'::jsonb")
  expect(MIG).not.toMatch(/update pipeline\.platform_toolset_settings|reader_rule_set_v1\(/)
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(MIG).not.toMatch(/\bdrop\s|\bdelete\s+from\b|cron\.schedule|https?:\/\/|\b[0-9a-f]{8}-[0-9a-f]{4}-/i)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2068")
})
