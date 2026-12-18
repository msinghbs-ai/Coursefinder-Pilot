// Guards: CF-247 s2049 Engine-StreamBBuildPrecheck (Platform Admin approval by name, Admin #3721 PC-V743-AU53-29): the Stream B read stage submits nothing while its pinned build is not the running one (wait, READER_BUILD_NOT_RUNNING; reads stay queued and recover on the next poll), separates busy-slot, build-mismatch and other before-work failures, and keeps the submit step's existing reuse for unchanged reads
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const M = fs.readFileSync('supabase/migrations/20261217184600_cf247_s2049_streamb_build_precheck.sql', 'utf8')
test('s2049: precheck before submission, distinct reasons, nothing else changed', () => {
  for (const s of ["if md <> 'd65f0816b20946f9aae85993f708a3e0'", "v_running:=security.reader_build_running_v1(); v_defer:=v_running is distinct from intended;",
                   " if not v_defer then  -- CF-247 s2049", "'READER_BUILD_NOT_RUNNING'", "'READER_SLOT_BUSY'", "'READER_BUILD_MISMATCH'", "'READER_FAILED_BEFORE_WORK'",
                   "create or replace function security.reader_build_running_v1()", "where x.run_id=p_run and x.state='reading' and exists ("]) expect(M).toContain(s)
  expect(M).not.toMatch(/update pipeline\.platform_toolset_settings|cron\.schedule|reader_build_confirm_v1\(/i)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
