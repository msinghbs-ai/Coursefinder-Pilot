// Guards: CF-247 s2202 FeeSchedule-RegistrationState part 2 (COORD-S1 release 257 §2, P0, inside the name approved in release 254): a fee list dry run that read the address stores the exact bytes it read as evidence (capture path, once per sha-256, own site and robots.txt) and records that evidence id; the state route compares only with the newest stored copy of the registered format, so a text rendering never decides a PDF list; a held list writes no fee.
// Source contract on the migration and the edge function (no database). The rolled-back database proof is supabase/tests/s2202_fee_schedule_dry_run_stores_file.sql; the handler replay is tests/uat/cf-247-ondemand-held-pdf-evidence.spec.mjs (QA).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217227900_cf247_s2202_fee_schedule_dry_run_stores_file.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const edge = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const dbt = fs.readFileSync('supabase/tests/s2202_fee_schedule_dry_run_stores_file.sql', 'utf8')
const route = body.slice(body.indexOf('create or replace function security.fee_schedule_registration_state_set_v1'), body.indexOf('$function$;', body.indexOf('create or replace function security.fee_schedule_registration_state_set_v1')))
const dry = edge.slice(edge.indexOf('// CF-247 s2202 (release 257 §2)'), edge.indexOf('c.rpc("svc_fee_schedule_dry_run_record_v1"'))

test('housekeeping header, pre-check of the replaced definitions, read-back; nothing dropped, deleted or temporary', () => {
  expect(sql).toMatch(/^-- Replaces: security\.fee_schedule_registration_state_set_v1 and security\.fee_schedule_dry_run_record_v1 bodies/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*s2202 pre-check/)
  expect(body).toMatch(/do \$rb\$[\s\S]*s2202 read-back/)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete\s+from\b/i)
  expect(body).not.toMatch(/create\s+temp/i)
  expect(body).not.toMatch(/https?:\/\//)
})

test('the state route compares only with the newest stored copy of the registered format', () => {
  expect(route).toContain("and (case when reg.format = 'html' then coalesce(e.mime_type, '') <> 'application/pdf'")
  expect(route).toContain("else e.mime_type = 'application/pdf' and e.storage_path ~* '[.]pdf$' end)")
  expect(route).toContain("and e.detail->>'sha256' = v_file")
  expect(route).toContain('and e.created_at >= reg.updated_at')
  expect(route).toContain("and e.detail->'codes_read' = security.fee_schedule_codes_key_v1(reg.codes)")
  expect(route).not.toMatch(/catalogue\.course_fees|_activate_/)
})

test('fee-schedule-etl dry_run stores the bytes it read through the capture path and records that evidence id', () => {
  expect(edge).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(3[3-9]|[4-9][0-9])";\s+\/\/ CF-247 s2202/)
  expect(dry).toContain('await c.rpc("svc_fee_schedule_capture_v1"')
  expect(dry).toContain('p_url: sc.url, p_sha256: sha')
  expect(dry).toContain('await c.storage.from("evidence").upload(path, b,')
  expect(dry).toContain('robotsDisallows(rb, su.pathname + su.search)')
  expect(dry).toContain('ownSite(c, sc.provider_cricos, su)')
  expect(dry).toContain('if (sc.format !== "html" && !isPdfRead) stored = { stored: false, reason: "NOT_THE_REGISTERED_FORMAT" };')
  expect(dry).not.toMatch(/svc_fee_schedule_apply|apply_verified/)
  expect(edge).toContain('p_evidence: capture?.evidence_id ?? stored.evidence_id ?? null')
  // stored only in mode dry_run: apply, register_source and preview_overlay have returned before this point
  const at = edge.indexOf('// CF-247 s2202 (release 257 §2)')
  expect(edge.lastIndexOf('if (mode === "apply") {', at)).toBeGreaterThan(edge.lastIndexOf('if (overlayMode) {', at))
})

test('rolled-back database test covers the rendering, once per sha-256, the PDF switch, a later PDF and unchanged fees', () => {
  for (const k of ['s2202 (1): a text rendering', 's2202 (2): the capture path', 's2202 (3): the dry run of the PDF copy', 's2202 (4): a dry run of an older PDF', 's2202 (5): a live fee row changed'])
    expect(dbt).toContain(k)
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED")
  expect(dbt).not.toMatch(/https?:\/\//)
})
