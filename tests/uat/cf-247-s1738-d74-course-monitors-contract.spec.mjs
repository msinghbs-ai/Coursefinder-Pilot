// Guards: D74 D-9 observes each active admitted Australian course link on its configured cadence, retaining changed exact evidence and using the existing signed recheck.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const sql = fs.readFileSync('supabase/migrations/20261213148000_cf247_s1738_d74_course_monitors.sql', 'utf8')
const worker = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
const direct = fs.readFileSync('supabase/functions/ondemand-crawl/provider-document.ts', 'utf8')

test('admits only active official links to the direct monitor and defers unproved sources', () => {
  expect(sql).toContain("l.status='active' and l.link_type in ('official_course','official')")
  expect(sql).toContain("co.iso_alpha2='AU'")
  expect(sql).toContain("d74.monitor_cadence_hours")
  expect(sql).toContain("ACTIVE_HTTPS_PROVIDER_HOST_UNPROVED")
  expect(sql).toContain("for update of w skip locked")
  expect(sql).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
  const monitor = worker.slice(worker.indexOf('async function checkCourseMonitors('), worker.indexOf('// The service sends one provider batch.'))
  expect(monitor).toContain('readProviderDocument(item.url, item.hosts, documentBytes, DIRECT_TIMEOUT_MS, 0, UA)')
  expect(monitor).toContain('document.finalUrl !== new URL(item.url).href')
  expect(monitor).not.toMatch(/fcClient|\.scrape\(/)
  expect(direct).toContain('if (challengeMarker(html)) throw new Error("DIRECT_CHALLENGE")')
  expect(direct).toContain('redirect: "manual"')
})

test('only changed retained evidence can enter the existing fenced text and field readers', () => {
  expect(sql).toContain("w.ticket=p_ticket and w.lease_until>now() and w.active")
  expect(sql).toContain("when watch.fingerprint=p_fingerprint then 'unchanged' else 'changed' end")
  expect(sql).toContain("o.bucket_id='evidence' and o.name=path")
  expect(sql).toContain("r.evidence_sha256=e.content_hash and r.status='ok' and i.fenced")
  expect(sql).toContain("when batch.state='pending_text' then 'page_text_v1' else 'fields_v1'")
  expect(sql).toContain('public.svc_ondemand_submit_v1(batch.provider_id,route,batch.ids')
  expect(sql).not.toMatch(/\b(update|insert into) catalogue\./i)
})
