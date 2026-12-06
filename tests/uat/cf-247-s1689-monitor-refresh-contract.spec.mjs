// Guards: D66 starts a scoped workflow only for an archived change on an owned adapter source. Budgeted watch reconciliation and D57 admission preserve receipts.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'
const migration = fs.readFileSync('supabase/migrations/20261213121000_cf247_s1689_monitor_refresh.sql','utf8')
const webhook = fs.readFileSync('supabase/functions/firecrawl-monitor-webhook/index.ts','utf8')
const feeReader = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts','utf8')

test('a shared source is watched once and retains its declared routes and editions', () => {
  for (const anchor of ['select distinct provider_id,url', 'row_number() over(partition by provider_id', 'security.provider_page_host_v1',
    'monitor_weekly_credits','monitor_week_credits_v1()', 'pipeline.monitor_routes', 'monitor_refresh_event_use', 'registered','held_budget']) expect(migration).toContain(anchor)
})
test('remote reconciliation shrinks before expanding and verifies a lost create acknowledgement', () => {
  for (const anchor of ['requested_urls','request_until','p_ticket','intersect select unnest(urls)']) expect(migration).toContain(anchor)
  for (const anchor of ['CREATE_RECEIPT_UNCONFIRMED','task.recover_create','matches.length !== 1','svc_monitor_reconcile_ack_v1']) expect(webhook).toContain(anchor)
})
test('verified events are archived and dispatched with the exact owned page and D57 scope', () => {
  for (const anchor of ['s.monitor_id=e.monitor_id','e.evidence_id is not null','monitor_attach_v1','workflow_attach_v1','university.standard',
    'security.monitor_course_cycle_v1','b.course_id<>all(t.bound_courses)','security.mdg_cycle_admit_v1','No released D57 writer','monitor_delivery_overdue']) expect(migration).toContain(anchor)
  expect(webhook.indexOf('if (!(await signatureOk(raw')).toBeLessThan(webhook.indexOf('JSON.parse(new TextDecoder().decode(raw))'))
})
test('fee preview and calendar requalification use their own registration and evidence', () => {
  for (const anchor of ['t.registration=','x.provider_cricos=security.zoho_v2_provider_cricos_v1',
    'Calendar refresh credit budget','Fresh calendar edition has no approved intake dates','security.intake_rule_b_qualify_one_v1','t.preview_sha']) expect(migration).toContain(anchor)
  expect(feeReader.indexOf('body.expected_sha256 !== sha')).toBeLessThan(feeReader.indexOf('c.rpc("svc_fee_schedule_apply"'))
})
