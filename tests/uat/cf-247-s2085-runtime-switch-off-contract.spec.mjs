// Guards: COORD-S1 release 83 (Platform Admin 20 Dec 2026 19:44; MANDATE-V743 rule 6 "On demand, not schedules"; RUNTIME-INVENTORY-V743): the
// scheduled automatic admission targets and lessons-hold are switched off and marked retiring (replaced by the on-demand run / Admit now); the
// snapshots and the reconciler run every 30 minutes; schedules and switches only, the on-demand engine, consumer and safety jobs untouched.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217191800_cf247_s2085_runtime_switch_off.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const offBlock = code.slice(code.indexOf('insert into cf_r83_off'), code.indexOf('create temporary table cf_r83_slow'))
const off = [...offBlock.matchAll(/\('([a-z0-9-]+)'\)/g)].map((m) => m[1])

test('the 58 switch-off targets are listed once each and none is a kept on-demand, consumer or safety job', () => {
  expect(off.length).toBe(58)
  expect(new Set(off).size).toBe(58)
  for (const k of ['bulk-admit', 'd74-descriptions', 'engine-kick', 'brain-streams', 'mapping-autobuild', 'course-page-cycle', 'd74-provider-consumer-daily']) {
    expect(off).toContain(k)
  }
  for (const kept of ['workflow-dispatch', 'reader-dispatch', 'mdg-evaluate', 'admit-now', 'mapping-carry-forward', 'edge-response-harvest',
    'reader-silent-sweep', 'ondemand-crawl-stale-close', 'website-sync-check', 'zoho-sync-check', 'consumer-api-guard', 'platform-alerts',
    'platform-health', 'health-hourly', 'firecrawl-credit', 'validator-batch', 'validator-recheck']) {
    expect(off).not.toContain(kept)
  }
})

test('switch off, lessons-hold and the register: retiring, replaced by the on-demand run / Admit now', () => {
  expect(code).toContain('set enabled = false, updated_at = now()')
  expect(code).toContain("select cron.alter_job(j.jobid, active := false) from cron.job j where j.jobname = 'lessons-hold' and j.active;")
  expect(code).toContain("'retiring', 'on-demand run / Admit now', 'CF-247 s2085',")
  expect(code).toContain("current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int,")
  expect(code).toContain("set status = case when pipeline.component_register.status = 'retired' then 'retired' else 'retiring' end,")
})

test('snapshots and the reconciler every 30 minutes; only the brain-only reconciler rules switch off', () => {
  for (const [k, s] of [['data-delivery', '1,31 * * * *'], ['course-coverage-build', '2,32 * * * *'], ['reconciler', '3,33 * * * *'],
    ['admin-summary-snapshots-refresh', '1,31 * * * *'], ['stats-15m', '16,46 * * * *'], ['monitor-refresh', '5,35 * * * *'],
    ['scholarship-domestic-rule', '13,43 * * * *']]) {
    expect(code).toMatch(new RegExp(`\\('${k}',\\s+'[^']+',\\s+'${s.replace(/[*]/g, '\\*')}'\\)`))
  }
  expect(code).toContain("where rule_key in ('brain_stall_observe', 'gap_reevaluate') and is_on;")
})

test('schedules and switches only: no function, job command, setting, table shape or consumer API change; nothing dropped', () => {
  expect(code).not.toMatch(/create (or replace )?(function|view|index)|alter table|drop |delete from|cron\.schedule|cron\.unschedule|platform_toolset_settings|website_|zoho_|pilot_write_valid/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
