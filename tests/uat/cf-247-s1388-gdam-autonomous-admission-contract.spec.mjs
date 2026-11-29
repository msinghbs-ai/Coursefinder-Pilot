// Guards: CF-247 s1388 (Platform Admin 29 Nov 2026 23:24 and 23:27 AEDT, PC-20261129-GDAM-FULL-FIELD-EXPANSION): governed data admission admits a proven English, fee, intake or deadline candidate through the field's existing writer under its own GDAM extractor once its domain is released after qualification; producer access covers allocated providers and its holder rotates it; Layer 4 only for genuine exceptions; Data Delivery and the Catalogue ledger show GDAM records; no new writer, queue, job or table
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261201220000_cf247_s1388_gdam_autonomous_admission.sql'), 'utf8')
const edge = fs.readFileSync(path.join(root, 'supabase/functions/dot-intake/index.ts'), 'utf8')
const ui = fs.readFileSync(path.join(root, 'src/GovernedIntake.jsx'), 'utf8')
const dd = fs.readFileSync(path.join(root, 'src/DataDelivery.jsx'), 'utf8')
const fn = (name) => {
  const start = mig.indexOf(`create or replace function ${name}(`)
  expect(start, name).toBeGreaterThan(-1)
  return mig.slice(start, mig.indexOf('$f$;', start))
}

test('every edited function is guarded on its live definition and edited only at anchors that occur once', () => {
  for (const f of ['security.structured_intake_submit_v1(text,text,jsonb,text)', 'security.structured_intake_next_v1()', 'security.structured_intake_record_v1(uuid,jsonb)',
    'public.svc_data_intake_v1(text,jsonb)', 'security.elr_det_record_v1(jsonb,text)', 'security.fid_det_record_v1(bigint,jsonb)', 'security.course_admissions_v1()']) {
    expect(mig).toContain(`('${f}', '`)
  }
  expect(mig).toMatch(/does not occur exactly once/)
  expect(mig).toMatch(/^-- Replaces: /m)
  expect(mig).toMatch(/^-- Retires: nothing/m)
})

test('no new writer, queue, job or table, and nothing is dropped', () => {
  expect(mig).not.toMatch(/cron\.schedule|create table (?!temporary|if not exists s1388)|drop (table|function|constraint|column)/i)
  expect(mig).toMatch(/create temporary table s1388_guard on commit drop/)
  expect(mig).toMatch(/post-check: active job count changed/)
  expect(mig).toMatch(/post-check: manual locks changed/)
  expect(mig).toMatch(/post-check: the fee writer changed/)
})

test('the adapter hands a proven candidate to the existing writers under its own extractor', () => {
  const a = fn('security.structured_intake_field_admit_v1')
  expect(a).toMatch(/security\.elr_det_record_v1\(/)
  expect(a).toMatch(/security\.fid_det_record_v1\(null,/)
  expect(a).toMatch(/set_config\('cf\.elr_extractor', v_x, true\)/)
  expect(a).toMatch(/set_config\('cf\.elr_extractor', '', true\)/)
  expect(a).toMatch(/v_x := 'gdam-' \|\| i\.submitter/)
  for (const h of ['HELD:COURSE_NOT_ACTIVE', 'HELD:SCOPE', 'HELD:IDENTITY', 'HELD:NO_BOUND_PAGE', 'HELD:BOUND_PAGE_DIFFERS', 'HELD:VALUE_NOT_IN_QUOTE', 'HELD:WRITER']) expect(a).toContain(h)
  expect(a).toMatch(/when 'layer4' then 'review'/)
  // the English writer keeps its own extractor unless a caller names one for the call
  expect(mig).toContain(`coalesce(nullif(current_setting('cf.elr_extractor', true), ''), 'elr-det-v1.0')`)
})

test('a domain is admitted automatically only after it is released; until then it is received and not leased', () => {
  expect(mig).toMatch(/'structured_intake\.released_domains'[\s\S]{0,900}'list', '\[\]'::jsonb/)
  expect(fn('security.structured_intake_open_domains_v1')).toMatch(/structured_intake\.released_domains/)
  expect(mig).toContain(`(i.status = 'received' and i.domain = any (security.structured_intake_open_domains_v1()))`)
  expect(mig).toMatch(/post-check: a domain was opened before its qualification/)
  expect(mig).toMatch(/waits for its one-time schema step \(PASTE-S1388-GDAM-DOMAINS\)/)
})

test('AER: a proven submission is the whole read unless the producer states complete = false', () => {
  expect(mig).toContain(`'dropped', case when coalesce((v_f->>'complete')::boolean, true) then '[]'::jsonb`)
})

test('producer access: several providers, rotation by the holder, chain revocation, the token never stored', () => {
  const r = fn('security.data_intake_capability_rotate_v1')
  for (const k of ['data_intake.rotate_window_hours', 'data_intake.rotate_overlap_hours', 'data_intake.rotate_max_days', 'data_intake.capability_max_hours']) expect(r).toContain(k)
  for (const h of ['HELD:ROTATION_TOO_EARLY', 'HELD:ALREADY_ROTATED', 'HELD:ROTATION_LIMIT', 'HELD:ROTATION_NOT_FOR_DOT']) expect(r).toContain(h)
  expect(r).toMatch(/encode\(extensions\.digest\(v_token, 'sha256'\), 'hex'\)/)
  expect(r).not.toMatch(/'token', v_token[^)]*\)\s*,\s*security\.system_actor_id/)  // the audit event carries no token
  expect(mig).toMatch(/revoking any capability of a rotated chain stops the chain/)
  expect(mig).toMatch(/HELD:PROVIDER_OUT_OF_SCOPE/)
  const v3 = fn('public.admin_data_intake_capability_issue_v3')
  expect(v3).toMatch(/current_role_rank\(\) >= 6/)
  expect(v3).toMatch(/data_intake\.capability_max_providers/)
  expect(v3).toMatch(/p_package, ''\) !~/)  // a package prefix is required
  expect(edge).toMatch(/const VERSION = "dot-intake-v0\.6\.0"/)
  expect(edge).toMatch(/name: "rotate_access"/)
  expect(edge).toMatch(/provider_id: \{ type: "string"/)
  expect(edge).toMatch(/\["upload", "finalise", "preview", "status", "rotate"\]/)
})

test('Data Delivery shows GDAM by domain, producer access and recent records; the Catalogue ledger lists GDAM admissions', () => {
  const s = fn('public.admin_data_intake_status_v1')
  for (const k of ["'received'", "'waiting_qualification'", "'verifying'", "'validated'", "'admitted'", "'published'", "'review'", "'held'", "'rejected'"]) expect(s).toContain(k)
  expect(s).toMatch(/current_role_rank\(\), 0\) >= 3/)
  expect(s).not.toMatch(/token_sha256/)
  expect(ui).toMatch(/rpc\('admin_data_intake_status_v1',\{\}\)/)
  expect(dd).toMatch(/<GovernedIntake rpc=\{rpc\} rank=\{rank\}\/>/)
  expect(mig).toMatch(/'gdam', i\.evidence_ids\[1\]/)
})
