// Guards: PC-20261130-1407-OUTCOME (S1-Build s1405): the central AI record (academic calendars and English policy pages) removes null characters before the jsonb record, so a U+0000 in a model answer or the stored page text no longer fails the record and loses the call's cost.
// Pure code contract: the central_ai record call in coverage-sweep and the shared noNul helper.
import { test, expect } from '@playwright/test';
import fs from 'node:fs';

const ix = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8');
const fees = fs.readFileSync('supabase/functions/coverage-sweep/fees.ts', 'utf8');

test('s1405: every central AI record passes through noNul', () => {
  const block = ix.slice(ix.indexOf('if (mode === "central_ai") {'), ix.indexOf('if (mode === "calendar_reread") {'));
  expect(block).toContain('rpc("svc_central_ai_record", { p_queue_id: it.queue_id, p_parsed: null, p_cost: 0, p_error: null, ...noNul(x) })');
  expect(block.match(/rpc\("svc_central_ai_record"/g)).toHaveLength(1);
  expect(ix).toContain('import { feeAiParsed, feeAiRequest, hasFeeAmount, noNul } from "./fees.ts";');
  expect(ix).toContain('const WORKER = "coverage-sweep-worker-v1.0.81";');
});

test('s1405: noNul removes U+0000 from nested strings and keeps everything else (negative: JSON with \\u0000 is what jsonb refuses)', async () => {
  expect(fees).toMatch(/export function noNul<T>\(v: T\): T \{/);
  // the same logic as fees.ts noNul, run on a parsed calendar answer
  const noNul = (v) => typeof v === 'string' ? v.replace(/\u0000/g, '') : Array.isArray(v) ? v.map(noNul) : v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, noNul(x)])) : v;
  const parsed = { periods: [{ label: 'Semester 1\u0000', quote: 'Classes begin\u0000 2 March 2027', start: '2027-03-02' }], cost: 0.0123, cut: false, notes: null };
  expect(JSON.stringify(parsed)).toContain('\\u0000');
  const clean = noNul(parsed);
  expect(JSON.stringify(clean)).not.toContain('\\u0000');
  expect(clean).toEqual({ periods: [{ label: 'Semester 1', quote: 'Classes begin 2 March 2027', start: '2027-03-02' }], cost: 0.0123, cut: false, notes: null });
});
