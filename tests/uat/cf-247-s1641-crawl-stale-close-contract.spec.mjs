// Guards: CF-247 s1641 (COORD-20261205-121 (3)): a running discovery crawl with no new stored page for ondemand.crawl_stale_minutes is closed by the catalogued every-10-minute job ondemand-crawl-stale-close through its own finish path (spend settled at the pages stored, request closed, marked failed with a STALE reason), never left running for ever
// CF-247 s1641. supabase/migrations/20261213093000_cf247_s1641_crawl_stale_close.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213093000_cf247_s1641_crawl_stale_close.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1641/stale-close-tests.sql', 'utf8')

test('governance: Replaces and Retires; setting; catalogued job with no number but the setting; nothing dropped', () => {
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: a crawl left running for ever/m)
  expect(M).toMatch(/\('pipeline', 'ondemand\.crawl_stale_minutes', '[^']+',\s+'[^']+',\s+'number', to_jsonb\(90\), 30, 1440, 'minutes'/)
  expect(M).toMatch(/insert into pipeline\.automation_catalogue \(jobname[^)]*\)\s*values \('ondemand-crawl-stale-close'/)
  expect(M).toContain("select cron.schedule('ondemand-crawl-stale-close', '*/10 * * * *', $cmd$select security.ondemand_crawl_stale_close_v1();$cmd$);")
  const code = M.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('a stale crawl closes through its own finish path, failed, with the reason kept', () => {
  expect(M).toContain("v_min int := security.pipeline_num_v1('ondemand.crawl_stale_minutes', 90)::int")
  expect(M).toMatch(/where c\.state = 'running' and c\.firecrawl_job_id is not null and c\.created_at < now\(\) - make_interval\(mins => v_min\)/)
  expect(M).toMatch(/coalesce\(\(select max\(e\.created_at\) from pipeline\.evidence_artifacts e where e\.created_at >= c\.created_at and e\.metadata->>'crawl_id' = c\.id::text\),\s+c\.created_at\) < now\(\) - make_interval\(mins => v_min\)/)
  expect(M).toContain('a := public.svc_ondemand_crawl_finish_v1(r.firecrawl_job_id, false, null, 0);')
  expect(M).toContain("update pipeline.ondemand_crawls set refused = coalesce(refused, 'STALE: no new page for ' || v_min || ' minutes') where id = r.id;")
  expect(M).not.toMatch(/create or replace function public\.svc_ondemand_crawl_finish_v1/)
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1641 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'STALE: no new page for %'", 'request_closed', 'a second run closes nothing', "schedule = '*/10 * * * *'"]) expect(CASES).toContain(s)
})
