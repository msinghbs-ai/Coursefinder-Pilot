// Guards: CF-247 s1658 (COORD-20261206-196; ruling C81): qualify_v2 baseline 'sample_only' judges first-write intakes on a checked sample (mapping.qualify_sample_pages pages; every row ok or ok_calendar; pages with rows at least mapping.activate_min_coverage), read by the service; mapping_qualify_pages_v1 lists stored HTML only; coverage never exceeds 1; a new university run supersedes an open run that fetched nothing
// CF-247 s1658. supabase/migrations/20261213102000_cf247_s1658_sample_only_and_fixes.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213102000_cf247_s1658_sample_only_and_fixes.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1658/sample-only-tests.sql', 'utf8')

test('governance: pre-checks, one setting, exact replacements, nothing dropped', () => {
  for (const h of ["not like '01848b21%'", "not like '4aa7c4a2%'", "not like 'b56b4f1f%'", "not like 'd9555921%'"]) expect(M).toContain(h)
  expect(M).toContain("('pipeline', 'mapping.qualify_sample_pages', ")
  expect(M).toMatch(/^-- Retires: fee coverage above 1/m)
  const code = M.replace(/\$(o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('sample_only in qualify_v2 and the service', () => {
  expect(M).toContain("if p_baseline = 'sample_only' then  -- s1658 (C81): first-write intakes, judged on a checked sample alone")
  expect(M).toContain("limit security.pipeline_num_v1('mapping.qualify_sample_pages', 20)::int")
  expect(M).toContain("v_int_pass := (r->>'sample_rows')::int > 0 and (r->>'sample_ok')::int = (r->>'sample_rows')::int")
  expect(M).toContain("and exists (select 1 from jsonb_each_text(coalesce(v.mapping->'calendar'->'periods', '{}'::jsonb)) cp where cp.value = m.d) then 'ok_calendar'")
  expect(M).toContain("elsif r->>'baseline' = 'sample_only' then  -- s1658 (C81): first-write intakes on a checked sample")
  expect(M).toContain("r->>'baseline' in ('admitted_subset', 'sample_only') and exists")
})

test('HTML pages only, coverage capped, a stale run superseded', () => {
  expect(M).toContain("and e.mime_type = 'text/html'  -- s1658")
  expect(M).toContain("'fee_agree', (select count(*) from f where pa is not null and ca is not null and coalesce(py, v_year) = v_year and (pa = ca")
  expect(M).toContain("v_cov := least(1, (r->>'fee_agree')::numeric / nullif((r->>'fee_pilot_read')::numeric, 0));")
  expect(M).toContain("report = r.report || jsonb_build_object('stop', 'SUPERSEDED by run ' || v_run)")
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1658 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'sample_only'", "'SAMPLE_PENDING'", "'SUPERSEDED by run '", "e.mime_type is distinct from 'text/html'"]) expect(CASES).toContain(s)
})
