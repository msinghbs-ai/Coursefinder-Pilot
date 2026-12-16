// Guards: CF-247 s1978 Engine-ContainerExecutionBoundary ECB-2 follow-up (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; Platform Admin 17 Dec 07:32 item 9): a Website or Zoho refresh request is pending until a pass starts after it, so a request made during a running pass is not lost; queue-first drain and the eight-hourly reconciliation unchanged
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217173800_cf247_s1978_ecb2_refresh_watermark.sql', 'utf8')
const FIX = fs.readFileSync('tests/fixtures/s1978/refresh-watermark-sql-test.sql', 'utf8')

test('the request watermark is the last pass start; a pass start is recorded; guarded; both consumers', () => {
  for (const md5 of ['686f7a4e395eb47a1426ee62ec088765', '017123a18c35580c0bccdb742cb3b707']) expect(MIG).toContain(`<> '${md5}' then raise exception`)
  expect(MIG).toContain("where ps.area = ''sync'' and ps.action = ''pass_started'' and ps.target = ''%s''), ''-infinity'')) then")
  expect(MIG).toContain("values (''sync'', ''pass_started'', ''%s'', jsonb_build_object(''last_pass_end'', v_last));  -- s1978")
  expect(MIG).toContain("foreach t in array array['website', 'zoho'] loop")
  expect(MIG).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
  for (const s of ['a request made during a running pass starts the next pass', 'once its pass has started the request is spent']) expect(FIX).toContain(s)
})
