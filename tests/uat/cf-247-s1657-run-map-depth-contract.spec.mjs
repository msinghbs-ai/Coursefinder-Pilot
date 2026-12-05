// Guards: CF-247 s1657 (COORD-20261206-194): a university run maps every host of the university (website and approved extra domains, security.ondemand_site_map_v2) and the website's course area from the active mapping; the plan matches a course by its code, the university's own code learned from its bound page address, or its exact title slug, inside the mapping's course-page pattern; the run is planned only when its plan holds course pages for university_run.min_plan_coverage of the linked courses (security.university_run_plan_gate_v1)
// CF-247 s1657. supabase/migrations/20261213101500_cf247_s1657_run_map_depth.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213101500_cf247_s1657_run_map_depth.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1657/map-depth-tests.sql', 'utf8')

test('governance: pre-checks, one setting, service-only grants, nothing dropped', () => {
  for (const h of ["not like '943fc29e%'", "not like '940b7e94%'", "not like 'cfb795d1%'"]) expect(M).toContain(h)
  expect(M).toContain("('pipeline', 'university_run.min_plan_coverage', ")
  for (const f of ['security.university_run_plan_gate_v1(uuid)', 'security.ondemand_site_map_v2(uuid, text, text[], text, text, uuid)']) expect(M).toContain(`grant execute on function ${f} to service_role;`)
  expect(M).toMatch(/^-- Retires: the single root map of a run/m)
  const code = M.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('hosts and course area mapped; a foreign host refused', () => {
  expect(M).toContain("v_hosts := array[v_web] || array(select x.domain from pipeline.provider_extra_domains x where x.provider_id = p_provider and x.state = 'approved' order by x.domain);")
  expect(M).toContain("if jsonb_typeof(v_disc->'include_paths') = 'array' then")
  expect(M).toContain("pth := substring(replace(v_pat, '\\.', '.') from '^[^/]*(/[A-Za-z0-9_/-]*)');")
  expect(M).toContain("raise exception 'INVALID_INPUT: % is not the provider''s own site or an approved extra domain'")
})

test('plan matching: own code from the bound page, mapping pattern; the gate', () => {
  expect(M).toContain("group by o.oc having count(distinct o.course_id) = 1),")
  expect(M).toContain("case when (bc.id is not null or bs.id is not null) and (v_pat is null or u.u ~* v_pat) then 'course'")
  expect(M).toContain("'stop', 'PLAN_COVERAGE_BELOW: ' || v_planned || ' of ' || v_linked || ' linked courses planned'")
  expect(M).toContain("if exists (select 1 from pipeline.university_site_maps m where m.run_id = p_run and m.state = 'starting') then return jsonb_build_object('ok', true, 'waiting', true); end if;")
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1657 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'[\"/study/\"]'::jsonb", "f.url like '%study-abroad%'", "'www.topuniversities.com'"]) expect(CASES).toContain(s)
})
