// Guards: CF-247 s1881, PR D "On-demand submit skips queued pages" (approved by name, Platform Admin 10 Dec 2026 10:42 AEDT; COORD-20261210-1045-DEVB): public.svc_ondemand_submit_v1 does not queue again a fresh item already waiting in a job in flight on the same route and reader version (reader_jobs open or running, or a dispatch queued or dispatched before the reader opens it), reports it as already_queued with the jobs holding it, and leaves reuse (PR-A A12) unchanged
// CF-247 s1881. supabase/migrations/20261214130100_cf247_s1881_ondemand_submit_skips_queued.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261214130100_cf247_s1881_ondemand_submit_skips_queued.sql', 'utf8')

test('the live definition is md5-checked and each edit point must be found exactly once', () => {
  expect(M).toContain("if md5(v_def) <> '4ba7593f2cf40a2fc8a64be2419f34f4' then")
  expect(M).toMatch(/is not found exactly once/)
  expect(M).toMatch(/^-- Replaces: public\.svc_ondemand_submit_v1/m)
  expect(M).toMatch(/^-- Retires: nothing/m)
})

test('a job is in flight while open or running, or while its dispatch waits before the reader opens it; same route and reader version only', () => {
  expect(M).toContain("where m.route = p_route and m.reader_version = v_ver")
  expect(M).toContain("j.state in ('open', 'running')")
  expect(M).toContain("not exists (select 1 from pipeline.reader_jobs j where j.id = m.job_id)")
  expect(M).toContain("q.state in ('queued', 'dispatched')")
  // done, failed, stopped and refused jobs never hold an item back
  expect(M).not.toMatch(/state in \([^)]*'(done|failed|stopped|refused)'/)
})

test('only fresh items are checked; reuse is unchanged; the answer reports already_queued and the jobs', () => {
  expect(M).toContain("unnest(coalesce(v_fresh, '{}'::uuid[]))")
  expect(M).toContain("select array_agg(x.id order by x.o) into v_fresh from unnest(v_fresh) with ordinality x(id, o) where x.id <> all (v_queued);")
  expect(M).not.toMatch(/into v_reuse from unnest\(v_reuse\)/)
  expect(M).toContain("'already_queued', coalesce(cardinality(v_queued), 0), 'already_queued_jobs', v_queued_jobs")
  expect(M).toContain("position('v_list := case v_pass when 1 then v_fresh else v_reuse end;' in v_new) = 0")
})

test('two submits on one route at once cannot both queue an item', () => {
  expect(M).toContain("perform pg_advisory_xact_lock(hashtextextended('ondemand_submit:' || p_route, 0));")
})
