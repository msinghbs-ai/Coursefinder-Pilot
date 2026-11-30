// Guards: PC-20261201-SINGLE-ENGINEERING-CHANNEL / GDAM P0 (S1-Build s1494, 1 Dec 2026): an entry PDF that native L3 would read (plan.send, budget on) but that reaches the read with under a minute of the call left goes back to the queue as "time budget" with no try spent; it is never held unread (the approved UCOL read of 1 Dec 06:06 AEDT was lost that way).
import { test, expect } from '@playwright/test';
import fs from 'node:fs';

const IX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8');

test('s1494: a native read with no time left is requeued, not held', () => {
  const at = IX.indexOf('// s1494: no minute left for the read');
  expect(at).toBeGreaterThan(0);
  const block = IX.slice(at - 200, at + 400);
  expect(block).toMatch(/if \(plan\.send && bud\?\.on === true && Date\.now\(\) - t0 >= BUDGET_MS - 60000\)/);
  expect(block).toMatch(/await rec\(\{ p_error: "time budget", p_cost: c1 \}\); tally\.native_l3_later = \(tally\.native_l3_later \|\| 0\) \+ 1; return;/);
  // the read itself still needs the minute, and the requeue comes first
  expect(IX.indexOf('Date.now() - t0 >= BUDGET_MS - 60000')).toBeLessThan(IX.indexOf('Date.now() - t0 < BUDGET_MS - 60000'));
  expect(IX).toContain('const WORKER = "coverage-sweep-worker-v1.0.78"');
});
