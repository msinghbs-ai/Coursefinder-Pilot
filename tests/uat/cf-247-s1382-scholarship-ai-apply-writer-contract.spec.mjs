// Guards: CF-247 s1382 (Platform Admin 29 Nov 2026 14:51 AEDT, DW-16/DW-29: maximum-value writer and criterion propagation): security.scholarship_ai_apply_v1 never writes an audience the answer's checks did not prove, and records a proven value ceiling (checks.value_is_maximum) as award_value_is_maximum only for the scholarship that answer admitted or re-applied, never over a person's value lock; no existing row is corrected by the migration.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261201182000_cf247_s1382_scholarship_audience_proof_and_maximum_writer.sql', 'utf8')

test('s1382 writer: an unproven audience is never written', () => {
  expect(sql).toContain("if not coalesce((e.checks->>'audience')::boolean, false) then v_aud := null; end if;")
})

test('s1382 writer: a proven ceiling sets award_value_is_maximum on the admitted or re-applied scholarship only, never over a value lock', () => {
  expect(sql).toContain("if coalesce((r->>'admitted')::boolean, false) then v_target := v_sid; end if;")
  expect(sql).toContain('v_target := e.scholarship_id;  -- s1382')
  expect(sql).toContain("if v_target is not null and coalesce((e.checks->>'value_is_maximum')::boolean, false) then")
  expect(sql).toContain("set award_value_is_maximum = true, updated_at = now()")
  expect(sql).toContain("s.award_value_type in ('fixed_amount', 'percentage') and s.award_value_is_maximum is distinct from true")
  expect(sql).toContain("k.field in ('award_amount', 'award_percentage', 'award_value_type')")
})

test('s1382 writer: anchored, idempotent and guarded; no table, job, setting, lock or data correction', () => {
  expect(sql).toContain("pg_get_functiondef('security.scholarship_ai_apply_v1(bigint)'::regprocedure)")
  expect(sql).toContain('found % times')
  expect(sql).toContain('already applied')
  expect(sql).toContain('security.consumer_api_check_v1()')
  expect(sql).toContain('manual locks changed')
  expect(sql).toContain('active job count changed')
  expect(sql).toMatch(/^-- Replaces: /m)
  expect(sql).toMatch(/^-- Retires: nothing\./m)
  expect(sql).not.toMatch(/create table|alter table|cron\.(schedule|alter_job)|platform_toolset_settings|manual_lock_set|insert into pipeline\.manual_locks/i)
  expect(sql).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  // the only row update is inside the edited function body (per answer), never a backfill in the migration itself
  expect(sql.split('update scholarship.scholarships').length - 1).toBe(1)
})
