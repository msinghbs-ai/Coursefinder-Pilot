// Guards: D56 and COORD-296 keep qualification separate from scheduled activation and protect the first-cycle write budget.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const sql = fs.readFileSync('supabase/tests/devc_autoswitch_probe.sql', 'utf8')

test('qualification hands off to the existing scheduler and records its own activation actor', () => {
  const handoff = sql.match(/do \$handoff\$([\s\S]+?)end \$handoff\$/)?.[1]
  expect(handoff).toContain("'d56_pending',true")
  expect(handoff).not.toContain('mapping_module_activate_service_v1(')
  expect(sql).toContain("('mapping-autoswitch',null,'select security.mapping_autoswitch_tick_v1()'")
  expect(sql).toContain("security.pipeline_num_v1('autoswitch.interval_minutes',15)")
  expect(sql).toContain("security.pipeline_num_v1('autoswitch.on',0)")
  expect(sql).toContain("switch_reason,'autoswitch'")
  expect(sql).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})

test('rollback protects only the scheduler activation and uses the exact first-cycle evidence', () => {
  const rollback = sql.match(/create function security\.mapping_autoswitch_rollback_v1[\s\S]+?end \$fn\$/)?.[0]
  expect(rollback).toContain("<=security.pipeline_num_v1('autoswitch.first_cycle_invalid_pct',5)")
  expect(rollback).toContain('latest_activation is distinct from switched.activation_id')
  expect(rollback).toContain('active_version=switched.previous_version')
  expect(rollback).toContain("'autoswitch_first_cycle_invalid'")
  expect(sql).toContain('u.mapping_versions->>p_module=a.version::text')
  expect(sql).toContain("case when p_module='fees' then result->>'fee_id' else result->>'intake_id' end")
  expect(sql).toContain("'after',item.after_write")
  expect(sql).toContain("'FIRST_CYCLE_PRODUCER_NOT_DEPLOYED'")
  expect(sql).toContain('switch_rolled_back=(select count(*)')
})
