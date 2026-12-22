// Guards: CF-247 s2078 UI-OnDemandRunNow per-field result (inside the Platform Admin's approval of UI-OnDemandRunNow, 20 Dec 2026; COORD-S1 release 63
// §2 item 3 and release 66 item 3; S2-Build #3972 shape): per university and field, admitted, unchanged, failed, held_by_reason and receipts, in the
// settled result (universities) and live in the request read (by_university); held route fields keep their typed hold; guarded edits; Rule 0.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217191000_cf247_s2078_ondemand_per_field_result.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2078_ondemand_per_field_result.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')

test('the live bodies are edited where they were read, each edit point once', () => {
  expect(MIG).toContain("pg_temp.cf_edit_def('security.ondemand_settle_v1(uuid)'::regprocedure, '4666e59c7356fc1bbb39fd8952e86bc3'")
  expect(MIG).toContain("pg_temp.cf_edit_def('public.admin_ondemand_requests_v1(uuid)'::regprocedure, '70452c006ed529d914ca0d4f264573a9'")
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('one read-only helper gives the #3972 field shape from the cycle and the route', () => {
  expect(code).toContain('create or replace function security.ondemand_run_fields_v1(p_run uuid, p_route jsonb)')
  expect(code).toMatch(/\nstable\nsecurity definer\n/)
  expect(code).toContain("o := jsonb_build_object('admitted', 0, 'unchanged', 0, 'failed', 0, 'held_by_reason', '{}'::jsonb, 'receipts', '[]'::jsonb,")
  expect(code).toContain("coalesce(sum(r.results_failed), 0) + coalesce(sum(r.recorded_missing), 0) + coalesce(sum(r.recorded_refused), 0) failed")
  expect(code).toContain("'held_by_reason', jsonb_build_object(h->>'hold', v_courses)")
  expect(code).toContain('revoke all on function security.ondemand_run_fields_v1(uuid, jsonb) from public, anon, authenticated;')
})

test('the settled result and the live request read both carry it', () => {
  expect(code).toContain("'universities', (select coalesce(jsonb_agg(jsonb_build_object('provider_id', u.provider_id, 'name', p.display_name, 'run_id', u.id,")
  expect(code).toContain("'by_university', (select coalesce(jsonb_agg(jsonb_build_object('provider_id', u.provider_id, 'name', p.display_name, 'run_id', u.id,")
  expect(code).toContain("security.ondemand_run_fields_v1(u.id, q.preview->'route')")
  expect(code).toContain("security.ondemand_run_fields_v1(u.id, r.preview->'route')")
})

test('the rolled-back proof checks the helper, the settle and the rank 4 read on planted rows', () => {
  expect(DBT).toContain("raise exception '(1) intakes counts %'")
  expect(DBT).toContain("raise exception '(2) result.universities %'")
  expect(DBT).toContain('coalesce(r.access_rank, r.rank) = 4')
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2078")
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
  expect(code).not.toMatch(/https?:\/\//)
})
