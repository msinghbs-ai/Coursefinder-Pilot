// Guards: CF-247 s1698 and COORD-285 pin university draft qualification to its exact reader job and the existing D56 gate.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const sql = fs.readFileSync('supabase/migrations/20261213135000_cf247_s1698_workflow_requalify.sql', 'utf8')

test('registers the requalify engine stage and an AU university queue without adding a cron job', () => {
  expect(sql).toContain("'requalify','validate','security.workflow_requalify_stage_v1")
  expect(sql).toContain("c.iso_alpha2='AU'")
  expect(sql).toContain("pt.code in ('university','university_college')")
  expect(sql).toContain('unique index workflow_requalifications_open_module_idx')
  expect(sql).not.toContain('cron.schedule')
})

test('pins the exact stored draft and never calls D56 for an unqualified or superseded module', () => {
  expect(sql).toContain("m.mappings->0->>'mapping_sha256'=p_sha256")
  expect(sql).toContain("answer->'modules_passed' ? work.module")
  expect(sql).toContain('current_version is distinct from work.base_version')
  expect(sql).toContain('security.mapping_module_activate_service_v1(work.provider_id,work.module,saved,v_reason)')
})
