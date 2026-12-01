// Guards: PC-20261130-1636-RESUME (S1-Build s1407): a rollup target that has never run keeps its first due minute when a tick defers it (the window looks back from the target's registration, within rollup.catch_up_minutes), so a deferred first run such as aer-validation-renew-matrix on 30 Nov is taken by the next tick with budget.
// Pure code contract: migration 20261205030000.
import { test, expect } from '@playwright/test';
import fs from 'node:fs';

const M = fs.readFileSync('supabase/migrations/20261205030000_cf247_s1407_rollup_first_due_catch_up.sql', 'utf8');

test('s1407: md5-guarded exact-once edit of the first-due window only', () => {
  expect(M).toContain("md5(pg_get_functiondef('security.rollup_tick_v1()'::regprocedure)) <> '8334604efa9f58c624a16948c715ceec'");
  expect(M).toContain("$o$greatest(coalesce(t.last_due_at + interval '1 minute', v_tick), v_tick - make_interval(mins => v_back))$o$");
  expect(M).toContain("$n$greatest(coalesce(t.last_due_at + interval '1 minute', date_trunc('minute', t.created_at), v_tick), v_tick - make_interval(mins => v_back))$n$");
  expect(M).toContain('does not occur exactly once');
  expect(M).toMatch(/^-- Replaces: security\.rollup_tick_v1/m);
  expect(M).toMatch(/^-- Retires: nothing$/m);
  expect(M).toContain('security.consumer_api_check_v1()');
});
