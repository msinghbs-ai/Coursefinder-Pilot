// Guards: CF-247 v2.15.273 (S36): Platform Admin, 14 Oct 2026 10:41: "create a job to enrich data for specific or multiple fields across uni or countries using scraper and ai in layer 2…
// CF-247 v2.15.273 (S36): Platform Admin, 14 Oct 2026 10:41: "create a job to enrich data for specific or multiple fields across uni or
// countries using scraper and ai in layer 2 and layer 3. Keep it simple"; decisions: build the full job first, campus lists admitted when
// the AI list and the course pages agree, international by the institution rule.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const read = f => fs.readFileSync(f, 'utf8')
const mig = read('supabase/migrations-archive/20261014013500_cf247_enrich_fields_job.sql')
const fix = read('supabase/migrations-archive/20261014013600_cf247_enrich_fields_fix_ai_next.sql')
const batch = read('supabase/migrations-archive/20261014013700_cf247_enrich_fields_ai_batching.sql')
const worker = read('supabase/functions/coverage-sweep/index.ts')

test('the job: field sources by country, one item per course and field, only missing values, never a hand-set value', () => {
  expect(mig).toContain('create table if not exists pipeline.field_source_rules (')
  expect(mig).toContain("('ALL', 'international', array['institution_rule', 'adapter', 'ai_stored']")
  expect(mig).toContain('unique nulls not distinct (job_id, provider_id, course_id, field)')
  expect(mig).toContain("values ('enrich_fields', 'Enrich fields',")
  expect(mig).toContain("if v_j.kind = 'enrich_fields' then return security.enrich_fields_slice_v1(p_id, p_items); end if;")
  // only missing values; hand locks respected
  expect(mig).toContain('where id = i.course_id and duration_value is null;')
  expect(mig).toContain("v_lock := exists (select 1 from pipeline.manual_locks l")
  // scraper only when the task allows it; AI within its daily guard
  expect(mig).toContain("continue when v_src = 'scraper' and not v_scr;")
  expect(mig).toContain("if not security.ai_use_allowed_v1('enrich_fields') then return 0; end if;")
  expect(mig).toContain("('enrich_fields', 'Enrich fields with AI', 5)")
  // campus lists: admitted when the course pages agree (a setting)
  expect(mig).toContain("security.pipeline_num_v1('enrich.campus_min_pages', 2)")
  // international: the IRCC list for Canada
  expect(mig).toContain("it.cc = 'CA' and exists (select 1 from catalogue.provider_identifiers i where i.provider_id = it.provider_id and i.scheme = 'ircc_dli')")
  expect(mig).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(fix).toContain("select jsonb_agg(g.x) from (")
  expect(batch).toContain("security.pipeline_num_v1('enrich.ai_items_per_call', 30)")
})

test('worker v0.22.0: every AI value must quote the stored page; the scraper reads a home page only when allowed and keeps a copy', () => {
  expect(worker).toContain('if (mode === "enrich_ai") {')
  expect(worker).toMatch(/const proven = val != null && on\(page, q\) && strong( && !feeLine)?;/)  // v0.23.2 adds the fee-line rule for duration
  expect(worker).toContain('if (!(await useFc("enrich_address", p.provider_id, p.website, true)))')
  expect(worker).toContain('const up = await c.storage.from("evidence").upload(path, await gzip(text)')
  expect(worker).toContain('if (d?.model && !String(d.model).startsWith(sentModel(d, mdl)))')
  // v0.22.1: stored copies read whether gzip or plain; v0.22.2: international needs a quote about the course's students or fees (not a site footer)
  expect(worker).toContain('if (buf[0] === 0x1f && buf[1] === 0x8b)')
  expect(worker).toContain('"only a site-wide line mentions international"')
})

test('the screen is retired: no menu tab, its address opens the Reader workbench, no fold on Data delivery', () => {
  // UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42; UI spec §1: hide the retired screens and redirect their addresses to the Reader workbench)
  expect(read('src/nav-map.js')).not.toContain("{ key: 'enrich', label: 'Enrich fields'")
  expect(read('src/nav-map.js')).toContain("enrich: { page: 'readers', tab: 'workbench' },")
  // UI-Untether-Cleanup (25 Dec 2026): the interim folds on Data delivery are retired too
  const main = read('src/mature-main.jsx')
  expect(main).not.toMatch(/TargetFold|DeliveryOperatorFolds|FieldCoverage/)
  expect(main).not.toMatch(/case'layer2'/)
})
