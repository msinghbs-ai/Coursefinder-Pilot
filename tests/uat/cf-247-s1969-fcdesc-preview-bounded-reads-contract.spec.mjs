// Guards: F-CDESC #3241 / D82 (CF-247 s1969, Engine-ContainerExecutionBoundary ECB-4 part; Platform Admin approval by name 16 Dec 2026 14:25 AEDT; COORD-S1 #3306): the description preview reads its cost and its day count by a bounded primary-key range, never the 30-day usage scan or a sequential scan; the day's room fails closed; nothing else in the preview or start gate changes
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217172600_cf247_s1969_fcdesc_preview_bounded_reads.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('F-CDESC: guarded on the reviewed body; three anchored edits; bounded reads; fail closed; no setting, table, cron or write', () => {
  expect(MIG).toContain("if md5(v_src) <> '7be9df01f6953e4e81062c09a77bb7c7' then raise exception")
  for (const what of ['declaration', 'day count', 'cost estimate']) expect(MIG).toContain(`'s1969: ${what} found % times, expected once'`)
  expect(MIG).toContain('where e.id > (select max(f.id) - 16000 from pipeline.field_enrich_items f)')
  expect(MIG).toContain("v_used := case when v_oldest > now() - interval '1 day' then 0 else v_cap - v_made end;")
  expect(MIG).toContain("if v_src like '%enrich_unit_costs_v1%' or v_src not like '%s1969: the newest primary-key range%' then raise exception")
  expect(CODE).not.toMatch(/platform_toolset_settings|create table|cron\.schedule|insert into|delete from|statement_timeout/i)
})
