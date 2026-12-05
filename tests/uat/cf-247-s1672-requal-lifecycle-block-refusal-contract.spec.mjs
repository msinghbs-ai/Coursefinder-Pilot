// Guards: CF-247 s1672 (COORD-204, -205; C86): a requalified (already qualified or active) mapping version keeps each passing module in pipeline.mapping_module_qualifications and the activation service reads the newest; the run gate leaves out courses on the Layer 1 lifecycle list (security.layer1_course_lifecycle_list_v1) and reports them, and the Layer 1 read carries the list; sample_only coverage counts pages matching intake_block_re; a refused capture always names its reason
// CF-247 s1672. supabase/migrations/20261213105500_cf247_s1672_requal_save_lifecycle_block_refusal.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213105500_cf247_s1672_requal_save_lifecycle_block_refusal.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1672/s1672-tests.sql', 'utf8')

test('governance: pre-checks, commented new table, service-only grants, nothing dropped', () => {
  for (const h of ["not like '9ea3349a%'", "not like '9ce24764%'", "not like 'a9ff0d97%'", "not like '3af9dff0%'", "not like '3321a896%'", "not like '06e58858%'"]) expect(M).toContain(h)
  expect(M).toContain('create table if not exists pipeline.mapping_module_qualifications (')
  expect(M).toContain('comment on table pipeline.mapping_module_qualifications is ')
  expect(M).toContain('grant execute on function security.layer1_course_lifecycle_list_v1(uuid) to service_role;')
  const code = M.replace(/\$(function|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('requalification kept per module and read by the service', () => {
  expect(M).toContain("if v.state in ('qualified', 'active') and (coalesce(v_fee_pass, false) or coalesce(v_int_pass, false)) then")
  expect(M).toContain("if r_mq.result is not null and (v.qualified_at is null or r_mq.saved_at > v.qualified_at) then")
})

test('lifecycle list, gate line, Layer 1 read; intake block; refusal reason', () => {
  expect(M).toContain("where e.area = 'layer1' and e.action = 'course_lifecycle_proposal'")
  expect(M).toContain("d.action = 'course_lifecycle_decided' and d.target = z.target and d.created_at > z.created_at")
  expect(M).toContain("and g.status = 'bound' and g.course_id <> all (v_l1)")
  expect(M).toContain("'on_lifecycle_list', cardinality(v_l1));")
  expect(M).toContain("v_result := v_result || jsonb_build_object('course_lifecycle_proposals', security.layer1_course_lifecycle_list_v1(null));")
  expect(M).toContain("'pages_without_block', (select coalesce(jsonb_agg(pgb.evidence_id), '[]'::jsonb) from pgb where not pgb.block),")
  expect(M).toContain("then 'PAGES_REFUSED: ' || (pages_refused + coalesce(p_refused, 0)) || ' page(s) refused; no reason reported yet' else refused end")
  expect(M).toContain("(refused is null or refused like 'PAGES_REFUSED:%')")
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1672 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'module_results_saved'", "'course_lifecycle_proposal'", "'(unclosed'", "'REDIRECTED'"]) expect(CASES).toContain(s)
})
