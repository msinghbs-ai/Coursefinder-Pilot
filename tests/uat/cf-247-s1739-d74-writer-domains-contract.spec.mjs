// Guards: D74 D-10 registers one governor per field, serialises competing fee routes and retires the exact replaced writer in the same migration.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213148500_cf247_s1739_d74_writer_domains.sql', 'utf8')

test('writer ownership is unique by field and the course and schedule paths share the same provider lock', () => {
  expect(migration).toContain('field text primary key')
  expect(migration).toContain("hashtextextended('current-course-tuition:'||p_provider,0)")
  for (const provider of ['p_provider', 'v_provider', 'fee_source.provider_id']) {
    expect(migration).toContain(`security.course_fee_writer_key_v1(${provider})`)
  }
  expect(migration).toContain('course-level IELTS. C91 provider-level policy has its own governed scope.')
})

test('only the established replaced jobs are switched off and their existing components retained', () => {
  expect(migration).toContain("security.pipeline_num_v1('mdg.daily_cycle_on',0)<>0")
  expect(migration).toContain("r.target_code='workflow-dispatch' and r.enabled and r.mode='live'")
  expect(migration).toContain('cron.alter_job(target.jobid,active=>false)')
  expect(migration).toContain("hygiene.retire_after_days',14")
  expect(migration).toContain("restore_blocked='D74 D-10")
  expect(migration).toContain("'d74_writer_domain_cutover'")
  expect(migration).not.toMatch(/cron\.(schedule|unschedule)\s*\(/)
})
