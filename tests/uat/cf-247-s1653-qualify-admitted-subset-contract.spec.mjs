// Guards: CF-247 s1653 (ruling C75): security.uni_adapter_mapping_qualify_v2 baseline 'admitted_subset' qualifies intakes as admitted ⊆ mapping by start date (fees exact), with mapping-only rows sampled (mapping.qualify_subset_sample) and checked against the stored page text; security.mapping_module_activate_service_v1 reads the subset figures and refuses SAMPLE_CHECK_FAILED or SAMPLE_PENDING
// CF-247 s1653. supabase/migrations/20261213099500_cf247_s1653_qualify_admitted_subset.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213099500_cf247_s1653_qualify_admitted_subset.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1653/subset-tests.sql', 'utf8')

test('governance: md5 pre-checks, one setting, exact replacements, nothing dropped', () => {
  expect(M).toContain("'858b6ab3ea238e7273d81ae8bc0b1888'"); expect(M).toContain("'056f97a09d3f30b55c183d402b2a733a'")
  expect(M).toContain("('pipeline', 'mapping.qualify_subset_sample', ")
  expect(M).toMatch(/^-- Replaces: security\.uni_adapter_mapping_qualify_v2/m); expect(M).toMatch(/^-- Retires: nothing/m)
  const code = M.replace(/\$(o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('qualify_v2: the baseline, the subset block, the sample verdicts, the pass rule and the save key', () => {
  expect(M).toContain("not in ('pilot', 'admitted', 'admitted_subset')")
  expect(M).toContain("where p_baseline in ('admitted', 'admitted_subset') and res.job_id = p_job")
  expect(M).toContain("where p_baseline = 'admitted_subset' and i.evidence_id = res.evidence_id")
  for (const s of ["'admitted_rows'", "'matched_rows'", "'mapping_only_rows'", "'pages_admitted'", "'pages_admitted_mapping_none'",
                   "'no_page_text'", "'quote_not_on_page'", "'ok_calendar'", "'date_not_in_quote'", "j2.route = 'page_text_v1'"]) expect(M).toContain(s)
  expect(M).toContain("limit security.pipeline_num_v1('mapping.qualify_subset_sample', 10)::int")
  expect(M).toContain("and not exists (select 1 from jsonb_array_elements(coalesce(r->'sample', '[]'::jsonb)) s where s->>'verdict' not in ('ok', 'ok_calendar'))")
  expect(M).toContain("case when p_baseline in ('admitted', 'admitted_subset') then 'against_admitted' else 'against_pilot' end")
})

test('the service: subset figures for intakes and the sample refusals', () => {
  expect(M).toContain("v_agree := (r->'subset'->>'matched_rows')::numeric / nullif((r->'subset'->>'admitted_rows')::numeric, 0);")
  expect(M).toContain("then 'SAMPLE_PENDING'"); expect(M).toContain("then 'SAMPLE_CHECK_FAILED'")
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1653 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'admitted_subset'", "'SAMPLE_CHECK_FAILED'", "'SAMPLE_PENDING'", "'AGREEMENT_BELOW: 0.9000%'", "sqlstate '22023'"]) expect(CASES).toContain(s)
})
