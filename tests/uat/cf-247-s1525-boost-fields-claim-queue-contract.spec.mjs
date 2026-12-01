// Guards: CF-247 s1525 (IQ-00605, SS-Programme-Control 1 Dec 2026 23:42 AEDT): the boost_fields claim reads a candidate queue refreshed out of the
// request path (rollup target, no cron row), keeps the inline build as the fallback when the queue is older than the setting, and admits nothing.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210223000_cf247_s1525_boost_fields_claim_queue.sql', 'utf8')
const claim = SQL.slice(SQL.indexOf('create or replace function security.boost_fields_claim_v1'), SQL.indexOf('insert into pipeline.rollup_targets'))
const refresh = SQL.slice(SQL.indexOf('create or replace function security.boost_fields_queue_refresh_v1'), SQL.indexOf('revoke all on function security.boost_fields_queue_refresh_v1'))

test('the claim reads the fresh queue, falls back to the inline build, and still skips items read or claimed since', () => {
  expect(claim).toContain("security.pipeline_num_v1('boost.fields_queue_max_age_minutes', 30)")
  expect(claim).toContain('from pipeline.boost_field_queue_state s where s.id = 1')
  expect(claim).toMatch(/if v_fresh then[\s\S]*from pipeline\.boost_field_queue q[\s\S]*not exists \(select 1 from pipeline\.boost_field_items x[\s\S]*else[\s\S]*with pages as/)
  expect(claim).toContain("'source', case when v_fresh then 'queue' else 'inline' end")
  expect(claim).not.toMatch(/insert into (catalogue|pipeline\.layer4)|update catalogue\./)
})

test('the refresh uses the same candidate rules and runs as a dispatcher target, not a cron job', () => {
  const rules = s => s.slice(s.indexOf('with pages as'), s.indexOf('select b.entity_id'))
  expect(rules(refresh)).toBe(rules(claim.slice(claim.indexOf('else'))))
  expect(refresh).toContain("pg_try_advisory_xact_lock(hashtext('cf247:boost_fields_queue'))")
  expect(SQL).toContain("'*/10 * * * *', 'A', 50, true, 'live'")
  expect(SQL).toMatch(/comment on table pipeline\.boost_field_queue is/)
  expect(SQL).toMatch(/comment on table pipeline\.boost_field_queue_state is/)
  expect(refresh).toContain('update pipeline.boost_field_queue_state set refreshed_at = now()')
  expect(SQL).toContain("'boost.fields_queue_max_age_minutes'")
  expect(SQL).not.toMatch(/cron\.(un)?schedule|\bdrop\s+(table|function|view|column|index|schema)\b/i)
})
