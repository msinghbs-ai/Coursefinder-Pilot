// Guards: CF-247 s1833 (COORD-20261208-455, found by SPRINT-A; s1804 fee schedule route): the fee schedule route of mapping qualification counts every qualified schedule source of the provider and passes at mapping.schedule_only_min_rows on the source's preview of bound rows, or, where a source has none, on the reporting-year courses holding an active international tuition fee from it; re-registering an existing schedule keeps the preview it computed (logged); no consumer API change
// CF-247 s1833. supabase/migrations/20261213280500_cf247_s1833_schedule_route_bound_rows.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213280500_cf247_s1833_schedule_route_bound_rows.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('the route reads every qualified schedule source: its preview, or the bound and admitted rows; the threshold is still the setting', () => {
  expect(M).toMatch(/^-- Replaces: security\.mapping_schedule_route_v1 as live on 8 Dec 2026 \(prosrc md5 f71c5e29f53df2e1c1e3025a4a4c0f8d\);$/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).toContain("<> 'f71c5e29f53df2e1c1e3025a4a4c0f8d' then")
  expect(body).toContain("case when jsonb_typeof(q.metadata->'preview') = 'object' and q.metadata->'preview' ? 'bound' then (q.metadata->'preview'->>'bound')::int")
  expect(body).toContain("where f.source_id = s.id and f.status = 'active' and f.audience = 'international' and f.fee_type = 'provider_current_tuition'")
  expect(body).toContain("and f.fee_year = security.d74_reporting_year_v1()) end bound,")
  expect(body).toContain("'passed', coalesce(x.bound, 0) >= security.pipeline_num_v1('mapping.schedule_only_min_rows', 5)::int,")
  expect(body).toContain("from src x order by coalesce(x.bound, 0) desc, x.created_at desc limit 1),")
  expect(body).toContain("jsonb_build_object('passed', false, 'reason', 'no qualified fee schedule source'))")
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
})

test('re-registering an existing schedule keeps its preview, logged with what it replaced', () => {
  expect(body).toContain("set metadata = coalesce(q.metadata, '{}'::jsonb) || jsonb_build_object('preview', preview, 'route', v_route, 'schedule_key', p_schedule,")
  expect(body).toContain("values('sources','fee_schedule_preview_refresh','pipeline.sources:'||src.id,")
  expect(body).toContain("'before',jsonb_build_object('preview',qual.metadata->'preview','route',qual.metadata->'route')));")
  expect(body).toContain("'preview',preview,'preview_written',true);")
  expect(body).toContain("raise exception 's1833: register anchor not found exactly once';")
})
