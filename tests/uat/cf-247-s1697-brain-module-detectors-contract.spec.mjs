// Guards: CF-247 s1697 retains exact D63 and E3 source identities and bounds module draft intake.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const sql = fs.readFileSync('supabase/migrations/20261213138000_cf247_s1697_brain_module_detectors.sql', 'utf8')

test('uses the newest exact module block and admits only overdue unqualified drafts', () => {
  expect(sql).toContain('select distinct on (m.provider_id,r.module)')
  expect(sql).toContain('security.mapping_module_field_v1(r.module)')
  expect(sql).toContain("m.state='draft' and m.created_at<=b.oldest_wait")
  expect(sql).toContain('(q.provider_id,q.version,q.module)=(m.provider_id,m.version,m.module)')
})

test('uses original plan-gap identities and a strict five per cent E3 threshold', () => {
  expect(sql).toContain('gap:=work.existing_gap')
  expect(sql).toContain("g.opened_by='plan_gate'")
  expect(sql).toContain('h.cohort_holds::numeric*20>h.cohort_events')
  expect(sql).toContain("e.adoption->'activated'='true'::jsonb")
  expect(sql).not.toMatch(/net\.http_(get|post)\s*\(/)
})

test('keeps small-provider steps gated by owned evidence and explicit C91 scope', () => {
  expect(sql).toContain("('missing_website',2,1,'registry_website_lookup'")
  expect(sql).toContain("('fee_list_missing',1,3,'schedule_preview'")
  expect(sql).toContain("('pdf_layout_unproven',1,1,'pdf_layout_check'")
  expect(sql).toContain("'c91_all_courses_or_named_level_proven'")
  expect(sql).toContain('end,s.success_test,1,false')
})
