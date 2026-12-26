// Guards: CF-247 s2203 AER-MatrixRowWithdraw (COORD-S1 release 256 §1; approved by the Platform Admin 26 Dec 2026 20:32): a governed route takes named live entry matrix rows out of service by row id with reason, actor, evidence and, above the setting, an approval reference; one receipt a row with the whole old row; locked and not-live rows refused; never a delete; restored exactly once by receipt; both consumers republished; a governed withdrawal stands at the keep-last trigger.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2203_aer_matrix_row_withdraw.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217227950_cf247_s2203_aer_matrix_row_withdraw.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2203_aer_matrix_row_withdraw.sql', 'utf8')
const fn = (name) => { const i = body.indexOf(`create or replace function ${name}(`); return body.slice(i, body.indexOf('$function$;', i)) }
const withdraw = fn('security.entry_matrix_row_withdraw_v1'), restore = fn('security.entry_matrix_row_restore_v1'), keep = fn('security.entry_row_keep_last_v1')

test('housekeeping header, md5 pre-check of the replaced keep-last body, grants, read-back; nothing dropped, deleted or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: security\.entry_row_keep_last_v1 body \(s1953; same signature\)$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*5b3521cd3615d990fb8aa9807e5c4245/)
  expect(body).toMatch(/do \$rb\$[\s\S]*s2203 read-back/)
  expect(body).toContain('grant execute on function security.entry_matrix_row_withdraw_v1(uuid[], text, text, text, uuid) to service_role;')
  expect(body).toContain('revoke all on function security.entry_matrix_row_restore_v1(bigint[], text, text) from public, anon, authenticated;')
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table)\b|\btruncate\b|create\s+temp/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|value_withdraw_v1\(|value_restore_v1\(/)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\./i)  // RULE 0 §5
})

test('the withdrawal: service or Platform Admin, reason and actor, the row limit setting, whole old row, locks, not live, never a delete', () => {
  expect(withdraw).toContain("coalesce(security.current_role_rank(), 0) < 6 then")
  expect(withdraw).toContain("security.pipeline_num_v1('govern.withdraw_max_rows', 20)")
  expect(withdraw).toContain("select * into er from catalogue.provider_entry_matrix where id = v_id for update;")
  expect(withdraw).toContain("v_before := to_jsonb(er);")
  expect(withdraw).toContain("elsif er.status is distinct from 'active' then v_why := 'not_active';")
  expect(withdraw).toContain("l.entity = 'provider' and l.entity_id = er.provider_id or l.entity = 'course' and l.entity_id = er.course_id")
  expect(withdraw).toContain("update catalogue.provider_entry_matrix set status = 'inactive', updated_at = now(),")
  expect(withdraw).toContain("where id = v_id and status = 'active';")
  expect(withdraw).toContain("values ('entry', 'entry_row_withdraw', v_id::text,")
  expect(withdraw).toContain("'approved_ref', v_ref, 'evidence_id', p_evidence, 'reversible', true,")
})

test('both consumers: a course row through gdam_publish_v1, a provider row by queueing its courses for the minute refresh', () => {
  for (const f of [withdraw, restore]) {
    expect(f).toContain("security.gdam_publish_v1(array(select distinct x from unnest(v_courses) x), 'courses', 'entry')")
    expect(f).toContain("search.course_refresh_request_v1(array(select d.course_id from search.course_documents d join catalogue.courses c on c.id = d.course_id")
  }
})

test('the restore reverses a receipt exactly and once, unless a live row holds its row hash or the row changed', () => {
  expect(restore).toContain("where id = v_id and area = 'entry' and action = 'entry_row_withdraw';")
  expect(restore).toContain("r.action = 'entry_row_restore' and r.detail->>'receipt_id' = v_id::text) then")
  expect(restore).toContain("x.id <> w.id and x.status = 'active' and x.row_hash = w.row_hash) then")
  expect(restore).toContain("update catalogue.provider_entry_matrix set status = v_back, status_reason = null, withdrawal_reason = null, updated_at = now()")
  expect(restore).toContain("where id = v_row and status = v_status;")
})

test('a governed withdrawal stands at the keep-last trigger; machine paths are still put back', () => {
  expect(keep).toContain("e.area = 'entry' and e.created_at = now() and e.action = 'entry_row_withdraw'")
  expect(keep).toContain("and e.target = new.id::text) then return null; end if;")
  expect(keep).toContain("set status = 'active',")
})

test('rolled-back database test covers each case', () => {
  for (const k of ['s2203 (a)', 's2203 (b)', 's2203 (c)', 's2203 (d)', 's2203 (e)', 's2203 (f)', 's2203 (g)', 's2203 (h)']) expect(dbt).toContain(k)
  expect(dbt).toContain('set constraints catalogue.entry_row_keep_last immediate;')
  expect(dbt).toContain("raise exception 'CF-DBTEST-PASSED")
  expect(dbt).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|https?:\/\//)
})
