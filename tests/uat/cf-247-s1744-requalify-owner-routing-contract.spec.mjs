// Guards: COORD-293 routes exact typed refusal evidence to the assigned owners and defers the same refused evidence before a repeat reader call.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213151000_cf247_s1744_requalify_owner_routing.sql', 'utf8')

test('routes one addressable pending item per provider and module without widening relay rights', () => {
  expect(migration).toContain('primary key(provider_id,module)')
  expect(migration).toContain('where next_item.draft_version<excluded.draft_version')
  expect(migration).toContain("coalesce(entry.owner_code,'AER')")
  expect(migration.match(/'AER2','COORD-20261206-268'/g)).toHaveLength(14)
  expect(migration).toContain('security.brain_requalify_owner_items_v1(p_limit integer,p_after text default null)')
  expect(migration).not.toMatch(/\brelay_post_v1\s*\(/)
})

test('retains the expected and observed evidence and defers identical refused input on the same or a later draft', () => {
  expect(migration).toContain("'expected',c.expected,'observed',item->'observed'")
  expect(migration).toContain("'evidence_id',c.evidence_id,'sha256',c.evidence_sha256")
  expect(migration).toContain("q.draft_version<=work.draft_version and q.run_id<>p_run")
  expect(migration).toContain("q.result->>'input_fingerprint'=fingerprint")
  expect(migration).toContain("'UNCHANGED_EVIDENCE_REFUSAL'")
})
