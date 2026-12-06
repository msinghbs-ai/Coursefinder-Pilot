// Guards: CF-247 s1696 opens typed crawl roadblocks through E3b using the existing D68 scheduler.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const sql = fs.readFileSync('supabase/migrations/20261213133250_cf247_s1696_brain_crawl_detector.sql', 'utf8')

test('uses a bounded crawl intake and excludes D68-only gaps from automatic D63 planning', () => {
  expect(sql).toContain('brain_crawl_ingest_v1(batch_size - opened_count)')
  expect(sql).toContain("x.gap_kind<>'d68_roadblock'")
  expect(sql).toContain("p_by is distinct from 'brain-detector'")
  expect(sql).toContain('on conflict(gap_id) do nothing')
  expect(sql).not.toMatch(/c\.(page_url|request_cookie|redirected_to)\b/)
  expect(sql).not.toMatch(/net\.http_(get|post)\s*\(/)
})
