// Guards: CF-247 s2181 Untether-Core / UniGovern (COORD-S1 release 186 item 2 (P0) and release 188; Platform Admin decision 25 Dec 2026 05:29, admin #5141): a wrong live course fee or start of any writer is taken out through one governed route (never deleted, one receipt with the old row, the projection follows) and restored exactly
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217219000_cf247_s2181_value_withdraw_route.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2181_value_withdraw.sql', 'utf8')

test('the withdrawal: fees and starts only, the service or the Platform Admin, a reason and an actor, an approval reference above the setting', () => {
  expect(code).toContain('create or replace function security.value_withdraw_v1(p_table text, p_row_ids uuid[], p_reason text, p_actor text,')
  expect(code).toContain("v_field := case p_table when 'catalogue.course_fees' then 'fees' when 'catalogue.course_intakes' then 'intakes' end;")
  expect(code).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then")
  expect(code).toContain("security.pipeline_num_v1('govern.withdraw_max_rows', 20)")
  expect(code).toContain("('pipeline', 'govern.withdraw_max_rows', 'Withdrawal route: rows withdrawn in one call without an approval reference',")
})

test('each row: under the field fence, never deleted, a locked or held course left alone, one receipt keeping the old row, the projection published', () => {
  expect(code).toContain("security.mdg_governed_begin_v1('value-withdraw:' || txid_current(), v_courses, array[v_field], null)")
  expect(code).toContain("m.field = any (v_locked)")
  expect(code).toContain("update catalogue.course_fees set status = v_after, updated_at = now(),")
  expect(code).toContain("update catalogue.course_intakes set status = v_after where id = v_id and status = 'active';")
  expect(code).toContain("'before', v_before, 'after', jsonb_build_object('status', v_after),")
  expect(code).toContain("'approved_ref', v_ref, 'evidence_id', p_evidence, 'reversible', true,")
  expect(code).toContain("security.gdam_publish_v1(array(select distinct x from unnest(v_done) x), 'courses', v_field)")
})

test('the restore reverses one receipt exactly, once, only while the row is as the withdrawal left it', () => {
  expect(code).toContain('create or replace function security.value_restore_v1(p_receipt_ids bigint[], p_reason text, p_actor text)')
  expect(code).toContain("r.action = 'value_restore' and r.detail->>'receipt_id' = v_id::text) then v_why := 'already_restored';")
  expect(code).toContain("where id = v_row and status = v_status;")
  expect(code).toContain("v_why := 'newer_active_row';")
})

test('housekeeping; no catalogue value; G3 untouched; nothing deleted; the rolled-back test covers each case', () => {
  expect(MIG).toMatch(/^-- Replaces: /m)
  expect(MIG).toMatch(/^-- Retires: /m)
  expect(code).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table)\b|\btruncate\b|create\s+temp/i)
  expect(code).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1/)
  expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\./i)  // RULE 0 §5
  expect(code).toContain('revoke all on function security.value_withdraw_v1(text, uuid[], text, text, text, uuid) from public, anon, authenticated;')
  expect(code).toContain('grant execute on function security.value_withdraw_v1(text, uuid[], text, text, text, uuid) to service_role;')
  for (const k of ['(p)', '(a)', '(b)', '(c)', '(d)', '(e)']) expect(DBT).toContain(k)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED")
})
