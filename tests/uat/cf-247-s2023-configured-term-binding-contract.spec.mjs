// Guards: CF-247 s2023 Engine-ConfiguredTermBinding (Platform Admin approval by name, Admin #3585 PC-V743-TERM-01): term-labelled course page rows are read with configured templates only, and only keys in an active authorised scope are verified
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
const MIG = fs.readFileSync('supabase/migrations/20261217182100_cf247_s2023_configured_term_binding.sql', 'utf8')
const code = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
test('s2023: interpretation is configuration, no catalogue value in the engine', () => {
  expect(MIG).toContain("'intakes', 'term_row_layout'")
  expect(code).not.toMatch(/https?:\/\/|\b(trimester|semester)\b|\b20[0-9]{2}-[0-9]{2}-[0-9]{2}\b|\b[0-9]{6}[A-Z]\b/i)
  expect(code).not.toMatch(/delete from|drop |cron\.schedule/i)
})
test('s2023: unlisted siblings are never verified', () => {
  expect(MIG).toContain("when not v_has_scope then 'AUTHORISED_SCOPE_MISSING'")
  expect(MIG).toContain("when not (j.iid = any (v_scope)) then 'OUT_OF_AUTHORISED_SCOPE'")
  const order = ['RETAINED_HASH_MISMATCH', 'TERM_ROW_', 'DEADLINE_PAST_DISPLAY_UNVERIFIED', 'MANUAL_LOCK', 'AUTHORISED_SCOPE_MISSING', 'OUT_OF_AUTHORISED_SCOPE', "else 'ROW_VERIFIED'"]
  const body = MIG.slice(MIG.indexOf('create or replace function security.d74_deadline_term_row_proofs_v1'))
  const at = order.map((s) => body.indexOf(s))
  expect(at.every((x, i) => x >= 0 && (i === 0 || x > at[i - 1]))).toBe(true)
})
test('s2023: the scope is audited and replaced, never edited in place', () => {
  expect(MIG).toContain("values ('d74', 'authorised_scope'")
  expect(MIG).toContain("create unique index if not exists d74_authorised_scopes_one_active")
  expect(MIG).toContain("set state = 'retired', retired_at = now()")
})
test('s2023: guarded edits pinned to the live bodies', () => {
  expect(MIG).toContain("'35d4319e66e657e0159e3394eeffd36a'")
  expect(MIG).toContain("'6307184be3e46da4a215ecf6ad2f9747'")
  expect(MIG).toContain('return query select * from security.d74_deadline_term_row_proofs_v1(p_provider, p_job, p_year);')
  expect(MIG).toContain('-- Replaces: nothing')
})
