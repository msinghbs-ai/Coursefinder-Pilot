// Guards: CF-247 s1562/s1563 (v7.1 item 2, capture before cutover; Platform Admin direction 3 Dec 2026 13:15 AEDT, Stage 1; admin
// docs/platform/globaled-pim/MASTER-DELTA-GAP-CONTROLLER-DESIGN.md §3.3): capture only on a material change, fee scope v3 (currency and basis are field
// bits), source events from stored evidence, one mask computation with settle v2 (ready, locked, Layer 4 under the C04 revision CAS), a bounded SKIP LOCKED
// evaluator, a keyset backfill that never overwrites an existing key, the fee scope v2 rows retired by domain (nothing deleted), and nothing switched on.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const A = fs.readFileSync('supabase/migrations/20261213030000_cf247_s1562_mdg_capture_and_evaluator.sql', 'utf8')
const B = fs.readFileSync('supabase/migrations/20261213031000_cf247_s1563_mdg_ledger_backfill.sql', 'utf8')

test('the capture triggers replace only the expected live definitions and mark nothing on a write that changes nothing material', () => {
  expect(A).toContain("md5(d) <> 'ab4da8fedadf338114274a8f410f8cbb'")
  expect(A).toContain("md5(d) <> '2526da43d4a751337e1e72d1b4e123b5'")
  expect(A).toMatch(/old\.course_id, old\.fee_type, old\.audience, old\.fee_year, old\.amount, old\.currency_code, old\.basis, coalesce\(old\.status, 'active'\)\)\s+is not distinct from/)
  expect(A).toMatch(/old\.course_id, old\.intake_label, old\.intake_year, old\.start_date, old\.application_deadline, old\.status\)\s+is not distinct from/)
})

test('fee scope v3 holds fee type, audience and year; amount, currency and basis are the field bits', () => {
  expect(A).toContain("jsonb_build_object('v', 3, 'fee_type', p_fee_type, 'audience', p_audience, 'fee_year', p_year)")
  expect(A).toContain('(bits: amount 1, currency 2, basis 4)')
  expect(A).not.toMatch(/mdg_fee_scope_v3\([^)]*currency/)
})

test('stored evidence on a bound course page marks the next-year tuition target and the intakes (two bounded upserts)', () => {
  expect(A).toContain('after update of evidence_id on pipeline.coverage_course_pages')
  expect(A).toContain("new.evidence_id is not distinct from old.evidence_id or new.status <> 'bound'")
})

test('settle v2 keeps the C04 revision CAS and sets ready only for applicable, unverified, unlocked keys outside Layer 4', () => {
  expect(A).toMatch(/and e\.revision = p_revision;\s+-- C04/)
  expect(A).toContain('~p_verified & ~p_locked & ~p_l4 & ~e.source_blocked_mask & ~e.changes_unavailable_mask')
  expect(A).toContain("for update skip locked loop")
  expect(A).toContain("'newer_event_kept', v_lost")
})

test('the backfill inserts only missing keys and the old fee scopes are retired by domain, not deleted', () => {
  expect(A.match(/on conflict \(entity_type, entity_id, domain, scope_key\) do nothing/g)?.length).toBe(2)
  expect(B).toContain("set domain = 'fees_v2_retired'")
  for (const s of [A, B]) {
    expect(s).toMatch(/^-- Replaces: /m)
    expect(s).toMatch(/^-- Retires: /m)
    expect(s).not.toMatch(/^\s*(delete from|drop (table|function|trigger))/im)
  }
})

test('nothing is switched on: no cron, dispatcher route, job or setting is written', () => {
  for (const s of [A, B]) {
    expect(s).not.toMatch(/cron\.(schedule|alter_job)/)
    expect(s).not.toMatch(/(insert into|update) pipeline\.(admission_rules|automation_catalogue|platform_toolset_settings|rollup_targets)/)
  }
})
