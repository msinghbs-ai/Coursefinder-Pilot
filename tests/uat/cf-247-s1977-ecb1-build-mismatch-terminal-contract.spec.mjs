// Guards: CF-247 s1977 Engine-ContainerExecutionBoundary ECB-1 follow-up (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; COORD-S1 #3354 §1): only the gateway's SLOT_BUSY is re-queued; BUILD_MISMATCH and any other refusal are a terminal failure; a retry is pinned to the current build, never the old one; requested_fields stay; a lost answer does not duplicate
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217173400_cf247_s1977_ecb1_build_mismatch_terminal.sql', 'utf8')
const CB = fs.readFileSync('supabase/functions/ondemand-reader-callback/index.ts', 'utf8')
const FIX = fs.readFileSync('tests/fixtures/s1977/requeue-repin-sql-test.sql', 'utf8')

test('the callback re-queues only SLOT_BUSY; BUILD_MISMATCH and other refusals are terminal, never answered 200', () => {
  expect(CB).toMatch(/const VERSION = "ondemand-reader-callback-v1\.5\.([5-9]|[1-9]\d+)";/)  // v1.5.5 or later (s2204 stop (b) test mode is v1.5.6)
  expect(CB).toContain('if (r.status === 409 && refusal !== "SLOT_BUSY")')
  expect(CB).toContain('error: refusal === "BUILD_MISMATCH" ? "BUILD_MISMATCH" : "GATEWAY_REFUSED"')
  expect(CB).toMatch(/terminal: true, job_id: g\.job_id, gateway: r\.status, workerVersion: VERSION \}, 409\)/)
  // the re-queue call comes after the refusal check
  expect(CB.indexOf('refusal !== "SLOT_BUSY"')).toBeLessThan(CB.indexOf('c.rpc("svc_reader_job_slot_busy_v1"'))
})

test('the retry takes the current build: guarded edits, pinned again or dropped, the same version everywhere', () => {
  expect(MIG).toContain("<> '248f36d2e326f24dc64987127e85fd57' then raise exception 's1977: security.reader_job_slot_busy_v1 is not the reviewed body'")
  expect(MIG).toContain("v_rv := regexp_replace(v_rv, '@[0-9a-f]{12}$', coalesce('@' || v_cur, ''));")
  expect(MIG).toContain("where j.route = q.body->>'route' and j.slot <> '-' and j.reader_build ~ '^[0-9a-f]{12}$' and j.items_done > coalesce(j.items_reused, 0)")
  expect((MIG.match(/case when v_rv is not null then jsonb_build_object\('reader_version', v_rv\) else '\{\}'::jsonb end/g) || []).length).toBe(3)
  expect(MIG).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
  for (const s of ['a pinned retry is pinned to the current build, never the old one', 'requested_fields stay with the retry', 'a lost answer does not duplicate',
                   'an unpinned version is unchanged', 'no current build known for the route: the pin is dropped, not kept']) expect(FIX).toContain(s)
})
