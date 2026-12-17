// Guards: CF-247 s2004 Engine-BindingDependencyRequalification (Platform Admin approval by name, 17 Dec 2026 23:13; v7.4.3 MAINT-04 dependency-only retry): an exception is requeued once when its cause changed after its input was requested; the fee-schedule step asks again, once, from the same pinned copy, only for an answered non-apply request older than the change; an apply is never repeated
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217180700_cf247_s2004_dependency_requalification.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s2004: guarded edits; the input time decides; one requeue per change; never an apply; never while pending', () => {
  expect(MIG).toContain("<> 'b13221f97cc33bf55c0788c2383a6788' then")
  expect(MIG).toContain("<> 'c768b1c3fb936c99ca2cce246f4547b7' then")
  expect(CODE).toContain("coalesce((select w.updated_at from pipeline.brain_fee_schedule_work w where w.gap_id = g.id), 'infinity'::timestamptz)")
  expect(CODE).toContain('security.brain_requeued_at_v1(g.id)) then')
  expect(CODE).toContain("p_action <> 'schedule_apply' and work.request_id is not null")
  expect(CODE).toContain('exists (select from net._http_response n0 where n0.id = work.request_id)')
  expect(CODE).toContain("work.updated_at < coalesce(security.gap_cause_changed_at_v1(gap.provider_id, coalesce(gap.module, 'fees')), '-infinity'::timestamptz)")
  expect(CODE).not.toMatch(/\b\d{5}[A-Z]\b|https?:\/\/|delete from|drop |cron\.schedule/i)
  const fx = fs.readFileSync('tests/fixtures/s2004/dependency-requalification-sql-test.sql', 'utf8')
  for (let n = 1; n <= 3; n++) expect(fx).toContain(`'PASS ${n} `)
})
