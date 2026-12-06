// Guards: D74 D-7 preserves manual locks and retains both source quotes for a newer official value held for Layer 4.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213147000_cf247_s1736_d74_source_changes.sql', 'utf8')

test('keeps a differing value as a source change with its evidentiary scope', () => {
  expect(migration).toContain('observed.captured_at<=previous.captured_at')
  expect(migration).toContain("'CONFLICTING_READ_SAME_BYTES'")
  expect(migration).toContain("'prior_quote',old_quote")
  expect(migration).toContain("'new_quote',new.quote")
  expect(migration).toContain('insert into pipeline.layer4_review_items')
  expect(migration).toContain("when locked then 'MANUAL_LOCK'")
  expect(migration).not.toMatch(/update catalogue\./)
})
