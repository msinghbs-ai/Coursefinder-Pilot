// Guards: CF-247 s2209 FeeSchedule-RegistrationState part 3 (COORD-S1 release 264 §2, a fix inside the approved name FeeSchedule-RegistrationState): where one registered address has two stored copies of the same bytes, the verified fee apply finds the fees it wrote under the copy the writer itself cited, so every written fee gets its receipt (no unreceipted, unpublished fee); the dry-run capture path reuses an existing readable copy of the same bytes at the address instead of adding a second row; the bytes, the address and the course binding are compared as before.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2209_fee_schedule_same_copy_receipt.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217227980_cf247_s2209_fee_schedule_same_copy_receipt.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2209_fee_schedule_same_copy_receipt.sql', 'utf8')
const fn = (name) => { const i = body.indexOf(`CREATE OR REPLACE FUNCTION ${name}(`); return body.slice(i, body.indexOf('$function$;', i)) }
const verified = fn('public.svc_fee_schedule_apply_verified_v1'), capture = fn('public.svc_fee_schedule_capture_v1')

test('housekeeping header, md5 pre-checks of both replaced bodies, read-back; nothing dropped, deleted or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: public\.svc_fee_schedule_apply_verified_v1 body .*public\.svc_fee_schedule_capture_v1 body/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*1528d4679376e7b4d4e552815b6c0572[\s\S]*c94bbc9e4fe70dc3b048dbc69236eb56[\s\S]*end \$pre\$/)
  expect(body).toMatch(/do \$rb\$[\s\S]*1c92e4add6b3bc266114261881856a20[\s\S]*s2209 read-back/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger)\b|\btruncate\b|create\s+temp|alter\s+table/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
})

test('the verified apply looks under the copy the writer cited and names that copy and its path on each receipt', () => {
  expect(verified).toContain("and e.id=coalesce((native_result->>'evidence_id')::uuid, retained.id) and e.source_url=reg.url")
  expect(verified).not.toContain('e.storage_path=retained.storage_path')
  expect(verified).toContain("select distinct on (f.id) f.*,x.quote into_witness,e.storage_path ev_path")
  expect(verified).toContain("'evidence',jsonb_build_object('id',f.evidence_id,'sha256',p_sha256,'url',reg.url,'storage_path',f.ev_path))")
  expect(verified).toContain('join pipeline.evidence_artifacts e on e.id=f.evidence_id and e.content_hash=p_sha256')  // the bytes still compared
  expect(verified.indexOf('native_result:=public.svc_fee_schedule_apply(')).toBeLessThan(verified.indexOf("e.id=coalesce((native_result->>'evidence_id')::uuid"))
})

test('the capture path reuses a readable copy of the same bytes at the address before adding a row', () => {
  const i = capture.indexOf('v_ev := security.fee_schedule_same_copy_v1(v_pid, p_url, p_sha256);'), j = capture.indexOf('insert into pipeline.evidence_artifacts')
  expect(i).toBeGreaterThan(0)
  expect(i).toBeLessThan(j)
})

test('rolled-back database test: each case', () => {
  for (const k of ['s2209 (A)', 's2209 (B)']) expect(dbt).toContain(k)
  expect(dbt).toContain('r := public.svc_fee_schedule_capture_v1(')
  expect(dbt).toContain('r := public.svc_fee_schedule_apply(')
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED s2209")
  expect(dbt).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|https?:\/\//)
})
