// Guards: CF-247 s1580 (DR-1 Step 1 proof, case C36; Platform Admin direction 3 Dec 2026 16:21 AEDT): a running reader container job can be force-restarted
// (container destroyed, Durable Object instance reset) through a signed gateway route, and resumes from its storage checkpoint; restarts are counted.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213044000_cf247_s1580_reader_job_forced_restart.sql', 'utf8')
const DO = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const CB = fs.readFileSync('supabase/functions/ondemand-reader-callback/index.ts', 'utf8')

test('the restart is signed, kills the container, resets the instance and keeps the checkpoint and alarm', () => {
  expect(DO).toContain('const isRestart = req.method === "POST" && /^\\/jobs\\/[0-9a-f-]{36}\\/restart$/.test(url.pathname);')
  expect(DO).toContain('if (isRestart) return env.READER_CONTAINER.getByName(slot).restartJob(url.pathname.split("/")[2]);')
  expect(DO).toContain('await this.ctx.storage.setAlarm(Date.now() + 2000);')
  expect(DO).toContain('await this.ctx.container.destroy("forced restart")')
  expect(DO).toContain('this.ctx.abort("forced restart (s1580)")')
  expect(CB).toContain('const sig = await hmac(key, ["POST", path, job, String(ts), slot, bodySha].join("\\n"));')
})

test('the platform entry point counts restarts and asks through the one-time nonce', () => {
  expect(M).toContain('add column if not exists restarts int not null default 0')
  expect(M).toContain("pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'restart'")
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
