// Guards: CF-247 s1761 (COORD-20261207-335, engine defect 1; C92): a requalification uses an admitted baseline only when the admitted rows sit on at least mapping.qualify_sample_pages of the draft's qualifying stored pages (the same evidence the qualification compares), otherwise sample_only; never wider than v1; the requalify stage calls it with the draft version; the requalification fingerprint includes the baseline rule; thresholds stay settings; nothing switched on; exact replacements, each found once
// CF-247 s1761. supabase/migrations/20261213165700_cf247_s1761_requalify_baseline_overlap.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213165700_cf247_s1761_requalify_baseline_overlap.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/d74_s1761_requalify_baseline_overlap.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: Replaces and Retires lines; nothing dropped or deleted; no setting, job or validator change', () => {
  expect(M).toMatch(/^-- Replaces: the baseline call in security\.workflow_requalify_stage_v1/m)
  expect(M).toMatch(/^-- Retires: requalification on an admitted baseline that shares no page with the draft/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate|update|insert)\b/im)
  expect(body).not.toMatch(/cron\.schedule|platform_toolset_settings|pilot_write_validator|mapping_module_activate/i)
})

test('v2 keeps v1 only with enough shared stored pages, by exact evidence; never wider than v1', () => {
  expect(body).toContain("sample_size integer:=security.pipeline_num_v1('mapping.qualify_sample_pages',20)::integer;")
  expect(body).toContain("if base='sample_only' then return base; end if;")
  expect(body).toContain("security.mapping_qualify_pages_v2(p_provider,p_version)->'pages'")
  expect(body).toContain('and f.fee_type=\'provider_current_tuition\' and f.evidence_id=any(pages);')
  expect(body).toContain('and i.start_date is not null and i.evidence_id=any(pages);')
  expect(body).toContain("return case when coalesce(overlap,0)<sample_size then 'sample_only' else base end;")
})

test('the stage calls v2 with the draft version and the fingerprint includes v2, each by one exact replacement', () => {
  expect(body).toContain("+security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer,work.draft_version));")
  expect(body).toContain("||pg_get_functiondef('security.d74_baseline_v2(uuid,text,integer,integer)'::regprocedure));")
  expect((body.match(/not the expected one';/g) || []).length).toBe(2)
})

test('the integration fixture proves WSU v6 and that v2 never widens v1', () => {
  expect(T).toContain("security.d74_baseline_v2(v_wsu, 'intakes', 2027, 6) is distinct from 'sample_only'")
  expect(T).toContain("security.d74_baseline_v2(v_wsu, 'fees', 2027, 6) is distinct from 'sample_only'")
  expect(T).toContain('T2.1 v2 widened fees at %')
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1761/)
})
