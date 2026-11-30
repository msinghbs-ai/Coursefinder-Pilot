// Guards: Supabase resource optimisation phase 2c (S1-Build s1408, PC-20261130-1636-RESUME "independently eligible work"): the Firecrawl panel refresh writes a provider's figures only when they change, and "Figures as at" still shows when the figures were last checked.
// Pure code contract: migration 20261205031000.
import { test, expect } from '@playwright/test';
import fs from 'node:fs';

const M = fs.readFileSync('supabase/migrations/20261205031000_cf247_s1408_firecrawl_panel_stats_diff.sql', 'utf8');

test('s1408: md5-guarded, exactly-once edits of the stats write and figures_at only', () => {
  expect(M).toContain("'098c8d6df542454266a4a3e17cd10db9'");
  expect(M).toContain("'ab006b5308bd5b810ef90c39bfdca1b4'");
  expect(M).toContain('and t.stats is distinct from c.s;');
  expect(M).toContain("greatest((select max(c.stats_at) from pipeline.firecrawl_target_cache c), (select f.refreshed_at from pipeline.firecrawl_panel_figures f where f.id = 1))");
  expect(M).toContain('does not occur exactly once');
  expect(M).toMatch(/^-- Replaces: security\.firecrawl_panel_refresh_v1/m);
  expect(M).toMatch(/^-- Retires: nothing$/m);
  expect(M).toContain('security.consumer_api_check_v1()');
});
