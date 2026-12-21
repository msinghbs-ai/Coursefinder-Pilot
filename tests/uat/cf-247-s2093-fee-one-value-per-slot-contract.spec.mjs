// Guards: COORD-S1 release 87 item 1 (P0; inside the approved on-demand engine item and Engine-ReaderGateMaintenance; MANDATE-ONDEMAND-V743 §3.5):
// a fee written by the native writer supersedes every other active row of its slot (course, audience, fee type, year, campus, basis) whatever its
// source key, keeps the old values in a reversible receipt, clears a duplicate on a re-run, keeps a lock, and Admit now counts "replaced" only then.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217192600_cf247_s2093_fee_one_value_per_slot.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2093_fee_one_value_per_slot.sql', 'utf8')

test('the slot is course, audience, fee type, year, campus and basis, whatever the source key; a slot that cannot be cleared writes nothing', () => {
  expect(code).toContain('create or replace function security.fee_slot_supersede_v1(p_keep uuid, p_owner text, p_prev jsonb default null, p_quote text default null)')
  expect(code).toContain('and x.fee_type = k.fee_type and x.fee_year is not distinct from k.fee_year and x.campus_id is not distinct from k.campus_id')
  expect(code).toContain('and x.basis is not distinct from k.basis')
  expect(code).not.toMatch(/x\.source_fee_key\s*=\s*k\.source_fee_key/)
  expect(code).toContain("raise exception 'SLOT_NOT_CLEARED:")
  expect(code).toContain("l.field in ('tuition', 'fees', 'all')) then\n    return null;")
  expect(code).toContain("revoke all on function security.fee_slot_supersede_v1(uuid, text, jsonb, text) from public, anon, authenticated;")
})

test('the old values are kept in a reversible pilot_write_v1 receipt', () => {
  expect(code).toContain("values ('fees', 'fee_slot_replace', k.id::text,")
  expect(code).toContain("jsonb_build_object('contract', 'pilot_write_v1'")
  expect(code).toContain("'reversible', true, 'reverse', jsonb_build_object('reactivate', coalesce(v_sup, '[]'::jsonb), 'restore', p_prev),")
  expect(code).toContain("'superseded_row_ids',")
})

test('the native writer clears the slot on a write and on an unchanged value with a duplicate (definition pinned)', () => {
  expect(code).toContain("'dc30d4bcf47ece76554e525b34409ea6'")
  expect(code).toContain("v_slot := security.fee_slot_supersede_v1(v_id, p_owner, v_prev, r->>'row_text');")
  expect(code).toContain("v_slot := security.fee_slot_supersede_v1(v_same, p_owner, null, r->>'row_text');")
  expect(code).toContain("update catalogue.course_fees x set last_verified_at = now() where x.id = v_same;")
})

test('Admit now counts replaced only from the receipt (definition pinned)', () => {
  expect(code).toContain("'797bd7e90a0fe3c6e284be07c37805be'")
  expect(code).toContain("and e.action = 'fee_slot_replace'")
  expect(code).toContain("'filled', case when f = 'fees' then greatest(coalesce((o->>'admitted')::int, 0) - v_rep, 0) else 0 end,")
  expect(code).toContain("'replaced', v_rep,")
})

test('the rolled-back database test covers replacement, receipt, neighbour, unchanged, re-run, in-place change and lock', () => {
  for (const k of ["'the new value did not replace: %'", "'an older row of the slot is still active, whatever its key'", "'the neighbouring slot was touched'",
    "'the receipt does not keep both old values: %'", "'an unchanged reading wrote a receipt'", "'a re-run did not clear the duplicate: %'",
    "'an in-place change did not keep the old amount: % / %'", "'a lock did not hold: %'", 'CF-DBTEST-PASSED s2093']) expect(DBT).toContain(k)
})

test('no university value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
