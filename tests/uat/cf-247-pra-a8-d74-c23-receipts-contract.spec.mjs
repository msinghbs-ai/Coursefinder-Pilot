// Guards: v7.2 PR-A A8 (PR-A approved by name by the Platform Admin 9 Dec 2026 17:45; alignment matrix A6, test case F3): every settled D74 batch that wrote values records its C23 acceptance, reusing the cycle C23 machinery: a complete reader job receipt, an outcome for every row judged, an acknowledged refresh revision per admitted course, and a read-back showing on Website v3 and Zoho v3 per admitted row.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261214012300_cf247_pra_a8_d74_c23_receipts.sql', 'utf8')
const fn = (name) => {
  const start = migration.indexOf(`create or replace function ${name}(`)
  expect(start, name).toBeGreaterThan(-1)
  return migration.slice(start, migration.indexOf('$function$;', start))
}

test('the four C23 parts per batch, from the same sources the cycles use', () => {
  const c = fn('security.d74_batch_c23_v1')
  expect(c).toContain('left join pipeline.reader_job_receipts_v1 r on r.job_id = b.job_id')
  expect(c).toContain("bool_and(d0.reason is not null and d0.reason <> 'ROW_VERIFIED')")
  expect(c).toContain("x.projection_contract = 'courses' and x.scope_key = v_scope")
  expect(c).toContain('and x.requested_at >= b.created_at')
  expect(c).toContain("when b.field = 'fees' then security.fee_readback_v2((e.detail->>'row_id')::uuid)")
  expect(c).toContain("when b.field in ('intakes', 'deadline') then security.intake_readback_v1((e.detail->>'row_id')::uuid)")
  expect(c).toContain("and b.state in ('done', 'stopped'));")
})

test('recorded for every settled batch that wrote values, re-evaluated while failing within a setting window', () => {
  const r = fn('security.d74_c23_record_v1')
  expect(r).toContain("where b.state in ('done', 'stopped')")
  expect(r).toContain('exists (select from pipeline.d74_row_dispositions d where d.batch_id = b.id and d.receipt_id is not null)')
  expect(r).toContain("security.pipeline_num_v1('d74.c23_recheck_hours', 48)")
  expect(r).toContain("security.pipeline_num_v1('d74.c23_batches_per_run', 50)")
  expect(r).toContain('evaluations = x.evaluations + 1')
  expect(migration).toContain('comment on table pipeline.d74_c23_receipts')
})

test('a catalogued dispatcher target, settings for every number, an admin read; nothing dropped', () => {
  expect(migration).toContain("values('d74-c23-receipts',null,'select security.d74_c23_record_v1()',md5('select security.d74_c23_record_v1()'),")
  expect(migration).toContain("values('d74-c23-receipts','Platform upkeep',")
  for (const k of ['d74.c23_batches_per_run', 'd74.c23_recheck_hours', 'd74.c23_detail_max']) expect(migration).toContain(`('pipeline','${k}',`)
  expect(fn('public.admin_d74_c23_v1')).toContain('coalesce(security.current_role_rank(), 0) < 3')
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
  expect(migration).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
