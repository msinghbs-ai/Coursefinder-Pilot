// Guards: UniScout saves its draft mapping with uni_adapter_mapping_save_v1's own argument order (provider, mapping, state, qualification, reason, source ref), and refused drafts of passed profiles are redone (fix to s1901 under the Platform Admin approvals of 11 Dec 2026 19:28, 22:56 and 23:06/23:07)
// CF-247 s1922. supabase/migrations/20261216080000_cf247_s1922_uniscout_draft_argument_order.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216080000_cf247_s1922_uniscout_draft_argument_order.sql', 'utf8')

test('draft call in the save function order; refused drafts redone; live body md5-checked; nothing dropped', () => {
  expect(s).toContain("''draft'', jsonb_build_object(''uniscout_profile'', p.id), v_reason || '': mapping blocks drafted from the University Profile'', ''uniscout:'' || p.id);")
  expect(s).toContain("'draft', jsonb_build_object('uniscout_profile', r.id),")
  expect(s).toContain("<> '9a9c85833f131d25d524ae71fea73bd9'")
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s)/i)
})
