// Guards: CF-247 s1697 retains exact D63 and E3 source identities, bounds module draft intake and preserves signed E3 decisions for Autonomy.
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


test('adds the signed controls without exposing a playbook write outside E3', () => {
  expect(sql).toContain('public.admin_brain_exception_decide_v1(p_gap_id bigint,p_choice text,p_reason text)')
  expect(sql).toContain("values ('brain','exception_decide',p_gap_id::text,to_jsonb(current_decision),actor_id)")
  expect(sql).toContain('public.admin_brain_digest_delivery_v1(p_channel text)')
  expect(sql).toContain('result:=public.admin_lesson_rule_batch_v1(p_job')
  expect(sql).toContain("r.execution_mode<>'pending_gate' and r.target is not null")
  expect(sql).toContain("'coverage_au',public.admin_brain_streams_v1()")
  expect(sql).toContain("'paid_daily_cap_usd',security.pipeline_num_v1('budgets.paid_daily_cap_usd',5)")
})
