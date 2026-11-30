// Guards: CF-247 s1498 (Platform Admin 1 Dec 2026 09:15 AEDT item 2: a governed intake item follows the Layer 4 decision on its review item; Gordon 112035B brought in line)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210020000_cf247_s1498_structured_intake_follows_layer4.sql', 'utf8')

test('only a proposed item moves, and only to the status its decision names', () => {
  expect(SQL).toContain("set status = case when l.status in ('approved', 'edited_approved') then 'admitted' else 'rejected' end,")
  expect(SQL).toContain("where l.id = p_review_item and si.review_item_id = l.id and si.status = 'proposed'")
  expect(SQL).toContain("and l.status in ('approved', 'edited_approved', 'rejected');")
})

test('the trigger fires once, when a pending item is decided, and the decided ones are brought in line once', () => {
  expect(SQL).toMatch(/create trigger layer4_review_items_structured_intake after update of status on pipeline\.layer4_review_items\s+for each row when \(old\.status = 'pending' and new\.status in \('approved', 'edited_approved', 'rejected'\)\)/)
  expect(SQL).toMatch(/select security\.structured_intake_follow_layer4_v1\(l\.id\)\s+from pipeline\.layer4_review_items l/)
  expect(SQL).toContain("raise exception 'post-check: a decided item is still proposed'")
})

test('nothing is admitted, dropped or deleted by it, and the consumer API, locks and cron are checked', () => {
  expect(SQL).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy|trigger)\b|\bdelete\s+from\b|cron\.schedule/i)
  expect(SQL).not.toMatch(/insert into catalogue\.|update catalogue\./i)
  expect(SQL).toContain("(v->>'functions')::int <> 75 or (v->>'relations')::int <> 48")
  expect(SQL).toMatch(/-- Replaces: nothing/)
  expect(SQL).toMatch(/-- Retires: nothing/)
  expect(SQL).toMatch(/revoke all on function security\.structured_intake_follow_layer4_v1\(uuid\) from public, anon, authenticated;/)
})
