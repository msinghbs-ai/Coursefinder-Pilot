// Guards: CF-247 s1655 (COORD-20261206-191): a site map's answer reaches the plan: public.svc_ondemand_site_map_store_v1 plans by equality joins (path tokens against course codes, path segments against exact title slugs) inside the statement time-out, and security.ondemand_site_map_v1 closes a map with no answer after site_map.stale_minutes (failed STALE, credit settled, run failed) before a new one
// CF-247 s1655. supabase/migrations/20261213100500_cf247_s1655_site_map_answer_fix.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213100500_cf247_s1655_site_map_answer_fix.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1655/site-map-tests.sql', 'utf8')

test('governance: pre-checks of s1654 functions, one setting, nothing dropped', () => {
  expect(M).toContain("not like '9e1d09b3%'"); expect(M).toContain("not like 'a0a8ae03%'")
  expect(M).toContain("('pipeline', 'site_map.stale_minutes', ")
  expect(M).toMatch(/^-- Replaces: public\.svc_ondemand_site_map_store_v1/m); expect(M).toMatch(/^-- Retires: the regular-expression plan match\./m)
  const code = M.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('the plan by equality joins; no per-address regular expression against every course', () => {
  expect(M).toContain("tok as (select distinct u.u, t.t from u cross join lateral regexp_split_to_table(u.path, '[^a-z0-9]+') t(t) where length(t.t) >= 4),")
  expect(M).toContain("bycode as (select tok.u, (array_agg(c.id order by length(c.code) desc, c.id))[1] id from tok join c on c.code = tok.t")
  expect(M).toContain("byslug as (select seg.u, case when count(distinct c.id) = 1 then min(c.id::text)::uuid end id from seg join c on c.slug = seg.s group by seg.u),")
  expect(M).not.toContain("u.l ~ ('[^a-z0-9]' || c.code")
})

test('a stale map is closed before a new map', () => {
  expect(M).toContain("and m.started_at < now() - make_interval(mins => security.pipeline_num_v1('site_map.stale_minutes', 10)::int) loop")
  expect(M).toContain("perform public.svc_ondemand_site_map_store_v1(v_recent.id, null, 1, 'STALE: no answer within site_map.stale_minutes');")
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1655 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["like 'STALE:%'", 'v_ms < 4000', "p.match_by = 'title_slug'"]) expect(CASES).toContain(s)
})
