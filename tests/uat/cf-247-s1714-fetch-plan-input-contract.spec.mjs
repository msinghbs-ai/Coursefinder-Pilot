// Guards: CF-247 s1714 records and isolates an invalid provider plan address while other governed fetch work can continue.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213135500_cf247_s1714_fetch_plan_input.sql','utf8')
test('retains per-address refusals and rethrows unrelated capture errors', () => {
  expect(migration).toContain("if why is null then raise; end if;")
  expect(migration).toContain("state='failed',fetch_refusal=why")
  expect(migration).toContain("and s.stage_kind='fetch' and s.engine_kind is null")
  expect(migration).toContain("and u.template_key='university.standard'")
  expect(migration).toContain('security.ondemand_page_capture_v2(r.provider_id, q.url')
})
