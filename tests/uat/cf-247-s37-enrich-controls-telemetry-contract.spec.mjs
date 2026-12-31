// Guards: CF-247 v2.15.275 (S37): Platform Admin, 14 Oct 2026 12:04: "make sure all config and limits can be controlled through UI ...
// CF-247 v2.15.275 (S37): Platform Admin, 14 Oct 2026 12:04: "make sure all config and limits can be controlled through UI ... maintain
// stats and telemetry. raise and use the scraper and AI accordingly."
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const read = f => fs.readFileSync(f, 'utf8')
const mig = read('supabase/migrations-archive/20261014013800_cf247_enrich_controls_and_telemetry.sql')
const worker = read('supabase/functions/coverage-sweep/index.ts')

test('worker values are settings; the worker reads them; nothing fixed in the enrich step', () => {
  expect(mig).toContain("('pipeline', 'enrich.page_chars', 'Enrich fields: page text the AI reads'")
  expect(mig).toContain("('pipeline', 'enrich.title_batch', 'Enrich fields: titles in one AI call'")
  expect(mig).toContain("or (s.toolset_key = 'pipeline' and s.key like 'enrich.%'));")
  expect(worker).toContain('const PAGE_CHARS = wsNum("enrich.page_chars", 24000), TITLE_BATCH = wsNum("enrich.title_batch", 20);')
  const seg = worker.slice(worker.indexOf('if (mode === "enrich_ai") {'), worker.indexOf('if (mode === "scholarship_inspect") {'))
  expect(seg).not.toMatch(/\.slice\(0, (24000|16000|20000)\)/)
  expect(seg).not.toContain('b += 20')
})

test('stats: hourly coverage snapshot (catalogued job), telemetry and the limits in force', () => {
  expect(mig).toContain("select cron.schedule('enrich-coverage-snapshot', '7 * * * *', 'select security.enrich_coverage_snapshot_v1()');")
  expect(mig).toContain("values ('enrich-coverage-snapshot', 'Reports', 50, 'Field coverage snapshot',")
  expect(mig).toContain("elsif p_action = 'stats' then")
  expect(mig).toContain("'ai_guard_usd', (select (value #>> '{}')::numeric from pipeline.platform_toolset_settings where toolset_key = 'openrouter' and key = 'guard_enrich_fields')")
  expect(mig).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

// v2.15.275 hotfix (scheduled check, 14 Oct 2026 15:24): an AI reply with a null character could not be recorded; its items used their
// tries while leased and were never settled, so batch 1 could not finish and batch 2 could not start.
test('hotfix: items that used their AI tries are settled as failed; null characters removed before recording', () => {
  const fix = fs.readFileSync('supabase/migrations-archive/20261014013900_cf247_enrich_settle_spent_items.sql', 'utf8')
  expect(fix).toContain("where e.job_id = p_id and e.attempts >= 3 and (e.state = 'ai' or (e.state = 'leased' and e.leased_until < now()));")
  expect(fix).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  const w = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
  expect(w).toContain('await rpc("svc_enrich_ai_record", { p_results: noNul(out) })')
  expect(w).toMatch(/const WORKER = "coverage-sweep-worker-v(?:[1-9]\d*\.\d+\.\d+|0\.(?:2[3-9]|[3-9]\d)\.\d+)";/)
})
