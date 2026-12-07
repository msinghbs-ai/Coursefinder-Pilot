// Guards: CF-247 s1811 (COORD-20261208-427 item 9 and COORD-20261208-430; Platform Admin 8 Dec 2026 09:24; G2; s1801 reader rules): D74 admits only from reader jobs on a qualified or active mapping version (candidate lists and the three batches); D74 receipts are withdrawn by a logged service function that never deletes, is capped by a setting and refreshes search; the sample_only fee check applies the fee reader rules admission applies.
// CF-247 s1811. supabase/migrations/20261213246200_cf247_s1811_d74_qualified_mapping_gate_and_withdraw.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213246200_cf247_s1811_d74_qualified_mapping_gate_and_withdraw.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: replaces named, nothing dropped or deleted, register rows, setting with label, range, unit and used_by (G2)', () => {
  expect(M).toMatch(/^-- Replaces: security\.d74_intake_candidates_v1, security\.d74_field_candidates_v1, security\.d74_intake_batch_v1, security\.d74_fee_batch_v1,/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).not.toMatch(/website_v2_|website_v3_|website_edge_|zoho_edge_|\bapi\./)
  expect(body).toMatch(/\('pipeline','d74\.withdraw_max_receipts','[^']+',\s*\n\s*'[^']+',\s*\n\s*'number','50',1,500,'receipts',\d+,'D74','security\.d74_receipt_withdraw_v1'/)
  for (const n of ['security.d74_job_mapping_qualified_v1', 'security.d74_receipt_withdraw_v1', 'd74.withdraw_max_receipts']) expect(body).toContain(`'${n}', 'L4 admit', 'Admission',`)
})

test('the gate: a job counts only when its manifest version of the university is qualified or active, or a module\'s active version', () => {
  expect(body).toContain("and v.state in ('qualified', 'active'))")
  expect(body).toContain('where s.provider_id = p_provider and s.active_version = (map->>\'mapping_version\')::integer)))')
  expect(body).toContain("and pg_input_is_valid(map->>'mapping_version', 'integer')")
  expect(body).toContain('and security.d74_job_mapping_qualified_v1(p.id,j.id)  -- s1811 (item 9)')
  expect(body).toContain("if not security.d74_job_mapping_qualified_v1(p_provider,p_job) then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;")
  for (const f of ['d74_intake_candidates_v1(integer,integer)', 'd74_field_candidates_v1(integer,integer)', 'd74_intake_batch_v1(uuid,uuid,integer,integer)', 'd74_fee_batch_v1(uuid,uuid,integer,integer)', 'd74_english_batch_v1(uuid,uuid,integer,integer)', 'mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb)']) {
    expect(body).toMatch(new RegExp(`select md5\\(prosrc\\) from pg_proc where oid = 'security\\.${f.replace(/[()]/g, '\\$&')}'::regprocedure\\) <> '[0-9a-f]{32}' then raise exception 'pre-check:`))
  }
  expect(body).toContain("raise exception 'post-check: an s1811 edit is not in the live body';")
})

test('the withdraw: service role only, D74 insert receipts on three tables, still active as admitted, fenced, never deleted, logged, capped, search refreshed', () => {
  expect(body).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;")
  expect(body).toContain('revoke all on function security.d74_receipt_withdraw_v1(bigint[], text, text) from public, anon, authenticated;')
  expect(body).toContain('grant execute on function security.d74_receipt_withdraw_v1(bigint[], text, text) to service_role;')
  expect(body).toContain("v_max integer := greatest(1, security.pipeline_num_v1('d74.withdraw_max_receipts', 50)::integer);")
  expect(body).toContain("a bulk withdrawal goes to the Platform Admin")
  expect(body).toContain("e.action = 'pilot_write_v1' and e.detail->>'by' = 'D74' and e.detail->>'write' = 'insert'")
  expect(body).toContain('elsif not security.d74_receipt_payload_active_v1(r.detail, r.course_id) then')
  expect(body).toContain("v_fence := security.mdg_governed_begin_v1('d74-withdraw:' || txid_current(), v_courses, v_domains, null);")
  expect(body).toContain("update catalogue.course_intakes set status = v_after where id = r.row_id and course_id = r.course_id and status = v_status;")
  expect(body).toContain("v_status := 'active'; v_after := 'inactive';  -- fixed: course_fees has no withdrawn status (check constraint)")
  expect(body).toContain("values (r.area, 'd74_receipt_withdraw', r.row_id::text,")
  expect(body).toContain("security.gdam_publish_v1(array(select distinct (x #>> '{}')::uuid from jsonb_array_elements(v_pub->v_scope) x), 'courses', v_scope)")
  expect(body).not.toMatch(/insert into pipeline\.manual_locks/)
})

test('430: the sample_only fee check reads the fee reader rules admission reads (periods, basis, AUD markers, foreign codes)', () => {
  for (const k of ['allowed_periods', 'basis_patterns', 'aud_markers', 'foreign_currency_codes']) expect(body).toContain(`security.reader_rule_v1(p_provider, 'fees', '${k}', null)`)
  expect(body).toContain("when not (f.per_raw = any (v_periods)) or not coalesce(f.q ~* v_basis_rx, false)")
  expect(body).toContain("then 'fee_basis_unproved'")
  expect(body).toContain("coalesce(res.output->'fee'->>'period', res.output->>'fee_period', '') per_raw,")
})
