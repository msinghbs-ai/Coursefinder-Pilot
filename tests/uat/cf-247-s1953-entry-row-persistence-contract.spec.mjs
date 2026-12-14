// Guards: Engine-EntryRowPersistence (Platform Admin named approval, 14 Dec 2026 13:24, PC-V73-20261214-10): an approved provider entry row taken out of service by a machine path stays live until a replacement of the same identity is admitted; a signed-in person's decision is never reverted; row values never change.
// CF-247 s1953. supabase/migrations/20261217100000_cf247_s1953_engine_entry_row_persistence.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261217100000_cf247_s1953_engine_entry_row_persistence.sql', 'utf8')

test('a deferred constraint trigger keeps the last approved row; persons are never reverted; nothing else is replaced', () => {
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(M).toContain('create constraint trigger entry_row_keep_last after update of status on catalogue.provider_entry_matrix')
  expect(M).toContain('deferrable initially deferred for each row')
  expect(M).toContain("when (old.status = 'active' and new.status is distinct from 'active')")
  expect(M).toContain('if auth.uid() is not null then return null; end if;')
  expect(M).toContain("x.provider_id = new.provider_id and x.row_hash = new.row_hash and x.status = 'active'")
  expect(M).toContain("security.pipeline_num_v1('aer.keep_last_approved_on', 1) < 1")
  // only status, status_reason, provenance and updated_at are written; no value column
  const upd = M.slice(M.indexOf('update catalogue.provider_entry_matrix x'), M.indexOf("where x.id = new.id and x.status is distinct from 'active';"))
  expect(upd).not.toMatch(/\b(min_value|min_grade|qualification_name|country_code|quote|conditions)\s*=/)
  // no existing function is replaced, nothing dropped
  expect((M.match(/create or replace function/g) || []).length).toBe(1)
  expect(M).not.toMatch(/\bdrop\s+(trigger|function|table)/i)
  expect(M).toContain("raise exception 's1953: the D74 build key moved'")
})
