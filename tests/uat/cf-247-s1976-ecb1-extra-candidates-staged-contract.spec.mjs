// Guards: CF-247 s1976 Engine-ContainerExecutionBoundary ECB-1 (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; 16:03 item 3; COORD-S1 #3319 ECB-1 remainder): the deadline and duration candidate search gives the same answer in a cheaper order, a done job with no closing date read is recorded complete for deadlines, and the D74 build key is kept
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217173100_cf247_s1976_ecb1_extra_candidates_staged.sql', 'utf8')

test('the search: guarded, cheap checks first, qualification once per job last, same order, compared before and after', () => {
  expect(MIG).toContain("<> '8ef0335ea3f4103f2011793b2b67fa68' then raise exception 's1976: security.d74_extra_candidates_v1 is not the reviewed body'")
  expect(MIG).toContain("<> 'd0f55a7d2f83e707aa2ee0af1c7062ea' then raise exception 's1976: security.d74_extra_fields_tick_v1 is not the reviewed body'")
  const order = ['), gates as materialized (', '), open_pairs as materialized (', '), read_pairs as materialized (', '), qualified as materialized (', '), eligible as (', '), next_per_field as (']
  let at = 0
  for (const o of order) { const i = MIG.indexOf(o, at); expect(i).toBeGreaterThan(at); at = i }
  expect(MIG).toContain("where security.d74_job_mapping_qualified_v1(q.provider_id, q.job_id)")
  expect(MIG).toContain("order by activity.last_batch_at nulls first, e.finished_at desc, e.provider_id, e.field, e.job_id")
  expect(MIG).toContain("raise exception 's1976 read-back: the search gives a different answer'")
})

test('the tick: a done job with no closing date read is complete for deadlines; the key is declared, never rejudged', () => {
  expect(MIG).toContain("insert into pipeline.d74_extra_job_completion(provider_id, job_id, field, reporting_year)")
  expect(MIG).toContain("and not exists (select from (select 1 from pipeline.reader_job_item_results r where r.job_id = j.id and r.status = 'ok'")
  expect(MIG).toContain("where fn not like 'd74_extra_candidates_v1(%' and fn not like 'd74_extra_fields_tick_v1(%';")
  expect(MIG).toMatch(/security\.d74_build_declare_v1\('s1976 [^']+', false\)/)
  expect(MIG).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
