// Guards: Platform Admin decision 1 Dec 2026 05:5x AEDT (Admin #1293 comment 7288717918, S1-Build s1493): the stale alert backlog left while the collector was off is closed unsent (failed, with its reason), never deleted and never sent, and only alerts from before the decision are touched.
import { test, expect } from '@playwright/test';
import fs from 'node:fs';

const M = fs.readFileSync('supabase/migrations/20261209044500_cf247_s1493_stale_alerts_not_sent.sql', 'utf8');
const code = M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n');

test('s1493: only pending alerts from before the decision are closed, as failed with the reason', () => {
  expect(M).toMatch(/^-- Replaces: nothing/m);
  expect(M).toMatch(/^-- Retires: nothing/m);
  expect(code).toMatch(/update pipeline\.platform_alerts\s+set status = 'failed'/);
  expect(code).toMatch(/where status = 'pending' and created_at < timestamptz '2026-12-01 05:50:00\+11';/);
  expect(code).toContain("last_error = 'not sent: stale");
  expect(code).not.toMatch(/delete from|truncate|drop (table|function|column|index)|platform_alerts_take_v1|net\.http/i);
});

test('s1493: guarded, audited and checked against the watchdog', () => {
  expect(code).toMatch(/if n > 300 then raise exception/);
  expect(code).toContain("'alerts_closed_unsent'");
  expect(code).toContain('security.platform_watchdog_v1()');
  expect(code).toMatch(/post-check: the watchdog still sees/);
  expect(code).toMatch(/post-check: active cron changed/);
  expect(code).toMatch(/post-check: manual locks changed/);
  expect(code).not.toMatch(/cron\.schedule|create table pipeline|platform_toolset_settings/);
});
