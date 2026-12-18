// Guards: CF-247 s2052 MAINT-05 comparison of jobs read on the active module mapping only (Engine/UI-ReaderGateMaintenance, admin #3498, #3664; PC-V743-AU53-29 Curtin e03e8b98): both comparison ticks skip a job the proof source would refuse as mapping_not_active, using the same field-to-module rule
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217184900_cf247_s2052_compare_active_mapping.sql', 'utf8')
test('s2052: both ticks require the active module mapping', () => {
  expect(M).toContain("create or replace function security.d74_job_read_active_module_v1(p_provider uuid, p_job uuid, p_field text)")
  expect(M).toContain("case p_field when 'fees' then 'fees' when 'english' then 'english' when 'duration' then null when 'delivery' then null else 'intakes' end")
  expect(M).toContain("array['security.d74_proof_compare_tick_v1()', 'security.proof_compare_confirmed_tick_v1()']")
  expect(M).not.toMatch(/update pipeline\.platform_toolset_settings|cron\.schedule/i)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
