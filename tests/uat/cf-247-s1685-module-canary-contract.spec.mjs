// Guards: CF-247 s1685 (D62 E3) weekly golden reads use owned, checksummed evidence and isolate drift to one university and module. Recipes remain drafts until qualified.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const sql = fs.readFileSync('supabase/migrations/20261213117000_cf247_s1685_module_canary_recipes.sql', 'utf8')

test('sandbox specimens use fresh fenced reader results and the normal write fence', () => {
  for (const part of ['and sandbox and template_key=', 'obs.fenced is not true', 'obs.evidence_sha256 is distinct from g.evidence_sha256',
    'obs.stored_by_job is distinct from c.job_id', 'obs.mapping_sha256 is distinct from c.mapping_hash', 'obs.reader_build is distinct from r.build',
    'order by p.id for share of p', 'GOLDEN_PAGE_HOLD', 'golden_page_failure', 'not u.sandbox', 'not r.sandbox']) {
    expect(sql).toContain(part)
  }
})

test('plan tries accepted first-party recipes on a stored sample before its gate', () => {
  const stage = sql.slice(sql.indexOf('CREATE OR REPLACE FUNCTION security.workflow_stage_v1('))
  expect(stage.indexOf('security.workflow_recipe_trial_v1(p_run)')).toBeGreaterThan(0)
  expect(stage.indexOf('security.workflow_recipe_trial_v1(p_run)')).toBeLessThan(stage.indexOf('security.university_run_plan_gate_v1(p_run)'))
  expect(sql).toContain('page.sha256_matches is not true')
  expect(sql).toContain("result.evidence_sha256=e.content_hash")
  expect(sql).toContain("security.uni_adapter_mapping_save_v1(r.provider_id,candidate,'draft'")
  expect(sql).not.toContain('security.mapping_module_activate_service_v1(')
})
