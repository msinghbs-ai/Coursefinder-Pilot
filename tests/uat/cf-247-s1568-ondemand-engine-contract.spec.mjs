// Guards: CF-247 s1568 to s1570 (OnDemand engine, Platform Admin direction 3 Dec 2026 13:15 AEDT, Stage 4a to 4c; admin ONDEMAND-ENGINE-DESIGN v0.3):
// mappings are versioned data and never active by loading (4a); an engine run is governed (qualified mapping, not parked, capability, request credit cap,
// fence, dispatch receipt), bounded (calls, credits, soft stop), metered (every fetch reserved and settled once) and parks the university (4b); stored
// captures are read first and a refused storage write fails the course (C31); fee-schedule-etl reads its schedules from data (4c).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MAP = fs.readFileSync('supabase/migrations/20261213038000_cf247_s1568_ondemand_engine.sql', 'utf8')
const RUN = MAP
const REG = fs.readFileSync('supabase/migrations/20261213039500_cf247_s1570_fee_schedule_registrations.sql', 'utf8')
const W = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
const OD = fs.readFileSync('supabase/functions/coverage-sweep/ondemand.ts', 'utf8')
const ETL = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')

test('4a: mappings are versioned data; loading or qualifying never activates; patterns name their year (C32)', () => {
  expect(MAP).toContain("raise exception 'INVALID_INPUT: a saved mapping is draft or qualified; activation is a separate step'")
  expect(MAP).toContain("raise exception 's1568 post-check: a mapping was activated'")
  expect(MAP).toContain('security.pattern_year_anchored_v1(v)')
  expect(MAP).toContain("('Murdoch University', 'qualified'")
  expect(OD).toContain('if (!anchored(p)) return null  // C32')
})

test('4b: a run is governed, bounded and parks the university', () => {
  for (const s of ["'no qualified mapping'", "'parked until '", "'a run of this university is in progress'", "'capability '"]) expect(RUN).toContain(s)
  expect(RUN).toContain("jsonb_build_object('credit_cap', p_credit_cap, 'run', v_run, 'engine', 'ondemand_engine')")
  expect(RUN).toContain("security.mdg_fence_claim_many_v1(v_ids, 'fees', 'ondemand:' || v_run::text)")
  expect(RUN).toContain('security.mdg_dispatch_prepare_v1(')
  expect(RUN).toContain('r.calls < r.max_calls and r.credits_used < r.credit_cap')
  expect(RUN).toContain('parked_until = case when p_error is null then security.ondemand_next_window_v1(v_map) end')
  expect(RUN).toContain('security.native_fee_admit_v1(v_rows, r.fence,')
  expect(RUN).toContain('-- C11: producer authority is checked again at every write')
})

test('4b worker: stored capture first, every fetch reserved and settled once, a refused storage write fails the course (C31)', () => {
  expect(W).toContain('if (mode === "ondemand_engine") {')
  expect(W).toContain('if (it.storage_path) { try { raw = await readEvidenceCopy(c, String(it.storage_path)); text = plainText(raw) }')
  expect(W).toContain('await rpc("svc_spend_reserve_v1", {')
  expect(W).toContain('await rpc("svc_spend_settle_v1", { p_key: key, p_actual: used,')
  expect(W).toContain('if (up.error || upMd.error) { bump("failed:storage_refused"); continue }')
  expect(W).toContain('if (!codes.includes(code)) { bump("held:cricos_differs"); continue }')
})

test('4c: fee-schedule-etl reads its schedules from data; the code list is retired', () => {
  expect(ETL).toContain('c.rpc("svc_fee_schedule_registrations_v2", { p_include_held: mode === "dry_run" })')  // PR-A A9: v2 in every mode
  expect(ETL).toContain('const SCHEDULES = schedulesFrom(reg);')
  expect(ETL).toContain('for (const [k, v] of Object.entries(rows || {}))')
  expect(ETL).not.toContain('federation_2026_commencing: {')
  expect(REG).toContain("where r.state = 'active'")
  expect(REG).toContain("('uow_intl_2027', '00102E',")
})

test('nothing switched on, nothing dropped', () => {
  for (const s of [MAP, RUN, REG]) {
    expect(s).toMatch(/^-- Replaces: /m)
    expect(s).toMatch(/^-- Retires: /m)
    expect(s).not.toMatch(/cron\.(schedule|alter_job)|^\s*(delete from|drop )/im)
    expect(s).not.toMatch(/(insert into|update) pipeline\.(admission_rules|automation_catalogue)/)
  }
  // the only certificate written is the scoped, six-hour Murdoch trial certificate (asserted below)
  expect(MAP.match(/insert into pipeline\.country_lane_capability/g)).toHaveLength(1)
  for (const s of [REG]) expect(s).not.toMatch(/pipeline\.country_lane_capability/)
})

test('4d: the reader container gains the ondemand domain and a signed /fields-v1 route, switched off until activation', () => {
  const G = fs.readFileSync('supabase/migrations/20261213039700_cf247_s1571_reader_container_ondemand_domain.sql', 'utf8')
  const GW = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
  const SV = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
  expect(G).toContain("'c621d72b2e11fafb9c6fa2e200d2ccb1'")
  expect(G).toContain("'intakes', 'ondemand'];")
  expect(G).toContain("'cloudflare_reader.route_ondemand', 'Reader container: OnDemand route'")
  expect(G).toContain("'number', to_jsonb(0), 0, 1, 'switch'")
  expect(GW).toContain('!["/process", "/fields-v1", "/jobs"].includes(url.pathname)')
  expect(SV).toContain('if (req.method === "POST" && url.pathname === "/fields-v1") {')
  expect(SV).toContain('return out(400, { ok: false, error: "SOURCE_HASH_MISMATCH", request_id: rid });')
})

test('4e: crawl discovery is off, reserves its whole limit first, verifies the webhook signature and stores before recording (C31)', () => {
  const F = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
  expect(MAP).toContain("when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'")
  expect(MAP).toContain("security.spend_reserve_v1('ondemand-crawl:' || v_id::text, v_limit, 'ondemand_crawl'")
  expect(MAP).toContain("security.pipeline_num_v1('ondemand.crawl_limit_factor', 1.3)")
  expect(F).toContain('if (!(await signatureOk(raw, req.headers.get("x-firecrawl-signature"), Deno.env.get("FIRECRAWL_WEBHOOK_SECRET")))) return j({ error: "UNAUTHORISED" }, 401);')
  expect(F).toContain('if (up.error || upMd.error) { refused++; continue }  // C31')
  expect(JSON.parse(fs.readFileSync('.github/edge-functions.json', 'utf8')).functions['ondemand-crawl']).toBe(false)
})

test('the Murdoch trial certificate is scoped, deterministic, admit_fee only and short-lived', () => {
  expect(MAP).toContain("'ondemand', 'mapping:v1', 'provider:' || p.id::text, 'DETERMINISTIC_ONLY', 'QUALIFIED'")
  expect(MAP).toContain("array['official_course_page'], array['admit_fee'], now(), now() + interval '6 hours'")
})

test('worker v1.0.93: the version and the regenerated prompt file agree; engine scrapes log as course_read with the run id', () => {
  expect(W).toContain('const WORKER = "coverage-sweep-worker-v1.0.94";')
  expect(JSON.parse(fs.readFileSync('docs/platform/ai-prompts.json', 'utf8')).worker).toBe('coverage-sweep-worker-v1.0.94')
  expect(W).toContain('{ use_case: "course_read", run_id: runId,')
})
