// Guards: CF-247 s1645 (FIB-015, C71 route 1): a draft mapping can qualify at any university with admitted values: security.uni_adapter_mapping_qualify_v2 compares a fields_v1 reading with the pilot's parsed reading (pilot, exactly as v1) or with the course's admitted values written from each page (admitted), kept independent of the mapping under test; v1 keeps its four arguments as the pilot wrapper; security.mapping_qualify_pages_v1 lists the usable pages
// CF-247 s1645. supabase/migrations/20261213094500_cf247_s1645_qualify_against_admitted.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213094500_cf247_s1645_qualify_against_admitted.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1645/qualify-tests.sql', 'utf8')

test('governance: live v1 checked first; Replaces and Retires; setting; nothing dropped', () => {
  expect(M).toContain("'security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)'::regprocedure)) <> '39c453a5020452180c86e0210f8445b2'")
  expect(M).toMatch(/^-- Replaces: security\.uni_adapter_mapping_qualify_v1 \(md5 39c453a5/m)
  expect(M).toMatch(/^-- Retires: nothing/m)
  expect(M).toContain("('pipeline', 'mapping.qualify_pages_max', ")
  const code = M.replace(/\$[a-z0-9]*\$[\s\S]*?\$[a-z0-9]*\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('v2 is built from the live v1 by exact replacements, each found once, then v1 becomes the pilot wrapper', () => {
  for (const s of ["raise exception 's1645: header not found once'", "raise exception 's1645: input check not found once'", "raise exception 's1645: pilot page set not found once'",
                   "raise exception 's1645: result line not found once'", "raise exception 's1645: save line not found once'"]) expect(M).toContain(s)
  expect(M).toContain("security.uni_adapter_mapping_qualify_v2(p_provider uuid, p_version integer, p_job uuid, p_reason text, p_baseline text DEFAULT ''pilot''::text)")
  expect(M).toContain("return security.uni_adapter_mapping_qualify_v2(p_provider, p_version, p_job, p_reason, 'pilot');")
  expect(M).toContain("if coalesce(p_baseline, '') not in ('pilot', 'admitted') then raise exception 'INVALID_INPUT: the baseline is pilot or admitted'")
})

test('the admitted baseline is independent of the mapping under test', () => {
  expect(M).toContain("and f.fee_type = 'provider_current_tuition' and f.basis is distinct from 'registered_total_course' and f.created_at < v.created_at")
  expect(M).toMatch(/not exists \(select 1 from pipeline\.mdg_cycles y where p_provider = any \(y\.provider_ids\) and f\.created_at >= y\.started_at\s+and f\.created_at <= coalesce\(y\.ended_at, now\(\)\)\)/)
  expect(M).toContain("'intakes', case when exists (select 1 from pipeline.mdg_cycles y where p_provider = any (y.provider_ids) and y.admitted_at is not null) then '[]'::jsonb")
  expect(M).toContain("where p_baseline = 'admitted' and res.job_id = p_job and res.status = 'ok' and cardinality(k.cs) = 1),")
  expect(M).toContain("case when p_baseline = 'admitted' then 'against_admitted' else 'against_pilot' end")
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1645 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'admitted'", 'mapping_qualify_pages_v1', "sqlstate '22023'", "(a - 'baseline') = (b - 'baseline')"]) expect(CASES).toContain(s)
})
