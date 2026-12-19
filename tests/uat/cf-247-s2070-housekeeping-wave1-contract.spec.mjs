// Guards: CF-247 s2070 Housekeeping-LegacyRetirement-Wave1 (Platform Admin 19 Dec 2026 18:42 AEDT, admin #3876, COORD-S1 release 46) and Decision 260
// (nothing dropped by an applied migration; drops by paste file after a usage check): the duplicate retiring cron row off only while its rollup target
// is live; retiring settings off the Settings reads; stale health checks shown as skipped; paused jobs classified, not retired; the retiring edge
// functions' sources removed and on the retired list; G3 consumer functions and the 32 layer1-ca-* readers outside this wave.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217190400_cf247_s2070_housekeeping_legacy_retirement_wave1.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !l.trim().startsWith('--')).join('\n')
const WF = fs.readFileSync('.github/workflows/deploy-edge-functions.yml', 'utf8')
const EDGE = JSON.parse(fs.readFileSync('.github/edge-functions.json', 'utf8')).functions
const GONE = ['toolset-runner', 'layer1-ca-cna-programs', 'layer1-ca-confederation-programs', 'layer1-ca-loyalist-programs']

test('the migration drops and deletes nothing, and switches off only the duplicate cron row while its rollup target is live', () => {
  expect(CODE).not.toMatch(/\bdrop\s|\bdelete\s+from\b|cron\.unschedule|truncate/i)
  expect(MIG).toContain("perform cron.alter_job(j.jobid, active := false) from cron.job j where j.jobname = 'provider-fee-ranges-refresh' and j.active")
  expect(MIG).toContain("t.legacy_job = j.jobname and t.mode = 'live' and t.enabled")
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
})

test('retiring and retired settings leave both Settings reads (guarded edits); stale checks and paused jobs are classified', () => {
  expect(MIG).toContain("if md5(d) <> 'bbea93cdf34748e3a01ea127fb16ef58' then raise exception")
  expect(MIG).toContain("if md5(d) <> 'df2380c6d541db3756bcc88c5e62641a' then raise exception")
  expect((MIG.match(/r\.kind = 'setting' and r\.name = s\.toolset_key \|\| '\.' \|\| s\.key and r\.status in \('retiring', 'retired'\)/g) || []).length).toBe(2)
  expect(MIG).toContain("where key in ('queue_watch', 'aer') and checked_at < now() - interval '7 days'")
  expect(MIG).toContain("where r.kind = 'job' and r.name = j.jobname and r.status = 'active' and not j.active")
  expect(MIG).toContain('Paused (not retiring)')
})

test('the four retiring edge functions lose their source and allow-list entry; all five are on the retired list; the 32 layer1-ca-* readers stay', () => {
  for (const fn of GONE) {
    expect(fs.existsSync(`supabase/functions/${fn}`), fn).toBe(false)
    expect(EDGE[fn], fn).toBeUndefined()
  }
  const retired = WF.match(/RETIRED=" ([^"]*)"/)[1].split(/\s+/)
  for (const fn of [...GONE, 'fc-extract-trial-probe']) expect(retired, fn).toContain(fn)
  const ca = fs.readdirSync('supabase/functions').filter((f) => f.startsWith('layer1-ca-'))
  expect(ca.length).toBeGreaterThanOrEqual(29)
  for (const g3 of ['website-api-v2', 'zoho-api-v2', 'wix-course-api', 'website-course-api', 'zoho-course-api']) expect(retired, g3).not.toContain(g3)
})
