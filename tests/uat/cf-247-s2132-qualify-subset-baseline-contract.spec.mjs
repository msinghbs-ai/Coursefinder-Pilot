// Guards: COORD-S1 release 117 item 4 (Engine-ReaderGateMaintenance; S3-FieldConfig UQ 20:57 and Swinburne 22:46 P0; MARATHON-PLAN-22-23-DEC
// §4 item 4): after a university's first admitted cycle, the admitted_subset intake baseline of uni_adapter_mapping_qualify_v2 is the course's
// active dated rows of the target year written from the job's own page, never empty; an active intakes version is never its own baseline; the
// other baselines are unchanged.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217197900_cf247_s2132_qualify_subset_baseline.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2132_qualify_subset_baseline.sql', 'utf8')

test('the admitted_subset baseline after a cycle is the job page\'s own active dated rows (edited against the definition read)', () => {
  expect(code).toContain("'security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure, '8934e682b34e7a2e208b802cf1e9b0e9'")
  expect(code).toContain("$oa$          'intakes', case when exists (select 1 from pipeline.mdg_cycles y where p_provider = any (y.provider_ids) and y.admitted_at is not null) then '[]'::jsonb$oa$")
  expect(code).toContain("'intakes', case when p_baseline = 'admitted_subset'")
  expect(code).toContain('from catalogue.course_intakes i where i.course_id = k.cs[1] and i.evidence_id = res.evidence_id and i.status = \'active\'')
  expect(code).toContain('and i.intake_year = v_year and i.start_date is not null) end')
})

test('an active intakes version is never its own baseline; other baselines keep the empty intake baseline after a cycle', () => {
  expect(code).toContain("case when exists (select 1 from pipeline.mapping_module_state ms where ms.provider_id = p_provider and ms.module = 'intakes'")
  expect(code).toContain("and ms.active_version = p_version) then '[]'::jsonb")
  expect(code).toContain("when exists (select 1 from pipeline.mdg_cycles y where p_provider = any (y.provider_ids) and y.admitted_at is not null) then '[]'::jsonb$na$")
  // thresholds and the sampled quote check are untouched
  expect(code).not.toMatch(/mapping\.qualify_intake_agree_min|ok_calendar/)
})

test('the rolled-back test covers every case and fails on a missing prerequisite', () => {
  for (const k of ["'(1) the admitted_subset baseline after an admitted cycle is still empty: %'",
    "'(2) the active intakes version was qualified against rows it may have written: %'",
    "'(3) the admitted baseline changed: pilot_only % agree %'", "'s2132-setup: ", 'CF-DBTEST-PASSED s2132'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
