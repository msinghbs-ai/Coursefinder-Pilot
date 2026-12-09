// Guards: CF-247 D74 one judgement per job (Pilot PR A, approved by name by the Platform Admin 10 Dec 2026 10:42 AEDT, COORD-20261210-1045-BUILD): the D74 page view reads the shared hosts once per call, the printed-CRICOS lookup has its index, and the fees/English batch size is a setting with a range wide enough that a job is proved and disposed in one batch; admission rules unchanged.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const m = fs.readFileSync('supabase/migrations/20261214120000_cf247_d74_one_judgement.sql', 'utf8')

test('the page view is md5-checked and the shared hosts become a scalar subquery, found exactly once', () => {
  expect(m).toContain("'474c0fd528c639525be997fecda53b1d'")
  expect(m).toContain("cross join (select security.d74_shared_hosts_v1(p_provider) hosts) scope  -- gold1-fix item 3: read once per call'")
  expect(m).toContain('cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts) scope')
  expect(m).toContain('is not found exactly once in security.d74_course_pages_v1')
  expect(m).toContain('did not take the change')
})

test('the printed-CRICOS lookup expression has a partial index; nothing else changes shape', () => {
  expect(m).toMatch(/create index if not exists course_registrations_cricos_code_norm_idx\s+on catalogue\.course_registrations \(upper\(btrim\(registration_code\)\)\) where lower\(scheme\) = 'cricos';/)
  expect(m).not.toMatch(/\balter\s+table\b/i)
})

test('batch sizes are settings with a sensible range; fees and English batches take a whole job', () => {
  for (const k of ['d74.field_rows_per_batch', 'd74.field_readbacks_per_batch', 'd74.intake_rows_per_batch', 'd74.intake_readbacks_per_batch']) expect(m).toContain(`('${k}', `)
  expect(m).toContain("('d74.field_rows_per_batch', 2000::numeric, to_jsonb(1000),")
  expect(m).toContain("('d74.field_readbacks_per_batch', 500::numeric, null::jsonb,")
  expect(m).toContain("('d74.intake_rows_per_batch', 2000::numeric, null::jsonb,")
  expect(m).toContain('the four batch-size settings did not take their ranges')
  expect(m).toContain("insert into pipeline.admin_control_events(area, action, target, detail)")
})

test('no admission function is replaced and nothing is dropped or deleted', () => {
  expect(m).not.toMatch(/create\s+or\s+replace\s+function/i)
  expect(m.match(/execute replace\(/g)).toHaveLength(1)
  expect([...m.matchAll(/'(security\.[a-z0-9_]+)\([a-z,]*\)'::regprocedure/g)].map((x) => x[1]).every((f) => f === 'security.d74_course_pages_v1')).toBe(true)
  expect(m).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|index)\b|\btruncate\b/i)
})
