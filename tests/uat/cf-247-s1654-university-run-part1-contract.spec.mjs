// Guards: CF-247 s1654 (D59, C73, D58; COORD-174/176/178, COORD-186 (3)): the university run part 1: run record and steps, one Firecrawl map of the university's own site (security.ondemand_site_map_v1, edge ondemand-crawl action map, at most every fetch.remap_days, one credit reserved and settled) filling the download plan (course by code or exact title slug, fee list, calendar, English policy; stored addresses never fetched again), security.university_run_start_v1 recording each module's mapping or 'no mapping', and the hourly lessons-hold job
// CF-247 s1654. supabase/migrations/20261213100000_cf247_s1654_university_run_part1.sql; supabase/functions/ondemand-crawl/index.ts v1.3.0
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213100000_cf247_s1654_university_run_part1.sql', 'utf8')
const E = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1654/run-tests.sql', 'utf8')

test('governance: four commented tables, settings, catalogued job, service-only grants, nothing dropped', () => {
  for (const t of ['university_runs', 'university_run_steps', 'university_site_maps', 'university_fetch_plans']) {
    expect(M).toContain(`create table if not exists pipeline.${t} (`); expect(M).toContain(`comment on table pipeline.${t} is `)
  }
  for (const k of ['fetch.remap_days', 'site_map.limit', 'lessons.hold_share_trigger', 'lessons.hold_min_count']) expect(M).toContain(`('pipeline', '${k}', `)
  expect(M).toContain("select cron.schedule('lessons-hold', '41 * * * *', $cmd$select security.lessons_hold_tick_v1();$cmd$);")
  expect(M).toContain("values ('lessons-hold', 'Platform upkeep',")
  for (const f of ['security.ondemand_site_map_v1(uuid, text[], text, text, uuid)', 'public.svc_ondemand_site_map_store_v1(uuid, text[], numeric, text)',
                   'security.university_run_start_v1(uuid, text)', 'security.lessons_hold_tick_v1()']) expect(M).toContain(`grant execute on function ${f} to service_role;`)
  expect(M).toMatch(/^-- Replaces: nothing\. Retires: nothing/m)
  const code = M.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('the map: own site only, reused within fetch.remap_days, one credit reserved and settled, plan by code or exact title slug', () => {
  expect(M).toContain("raise exception 'INVALID_INPUT: the provider has no registered website'")
  expect(M).toContain("and m.started_at > now() - make_interval(days => security.pipeline_num_v1('fetch.remap_days', 30)::int)")
  expect(M).toContain("v_res := security.spend_reserve_v1('site-map:' || v_id::text, 1, 'course_site_map'")
  expect(M).toContain("perform security.spend_settle_v1(m.reservation_key,")
  expect(M).toContain("perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'map',")
  expect(M).toContain("where c.code ~ '^[a-z0-9]{4,}$' and u.l ~ ('[^a-z0-9]' || c.code || '([^a-z0-9]|$)')")
  expect(M).toContain("(select case when count(*) = 1 then min(c.id::text)::uuid end from c where c.slug is not null")
  expect(M).toContain("case when e.id is null then 'planned' else 'stored' end")
})

test('the run: each module recorded or no mapping; the edge map action through fcClient with a fixed time-out', () => {
  expect(M).toContain("foreach m in array array['link', 'fees', 'intakes', 'english', 'entry', 'description', 'scholarships'] loop")
  expect(M).toContain("coalesce(to_jsonb(v), to_jsonb('no mapping'::text))")
  expect(E).toMatch(/const VERSION = "ondemand-crawl-v1\.([3-9]|[1-9][0-9])\.[0-9]+";/)  // s1673: v1.4.0 keeps the s1654 map action
  expect(E).toContain('const MAP_FC_TIMEOUT_MS = 60000;  // fixed: API time-out of one Firecrawl site map')
  expect(E).toContain('{ use_case: "course_site_map", provider_id: b.provider_id ? String(b.provider_id) : null, url: String(b.url) }, { timeoutMs: MAP_FC_TIMEOUT_MS });')
  expect(E).toContain('if (b.action === "map") { const out = await mapSite(c, b);')
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1654 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'no mapping'", "'FIRECRAWL_MAP_502'", "(r->>'reused')::boolean", "p.match_by = 'title_slug'"]) expect(CASES).toContain(s)
})
