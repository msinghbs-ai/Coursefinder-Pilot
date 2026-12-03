// Guards: CF-247 s1579 (DR-1 Step 2, Platform Admin direction 3 Dec 2026 16:21 AEDT): Edge is claim, sign, dispatch, record. Every edge call made through
// svc_pilot_submit_nonce carries an x-run-id and a durable leased row (pipeline.edge_invocations); the harvest records each outcome every minute
// (546 / CPU time exceeded / no answer past the lease = killed_by_runtime, C33 to C35), retries only functions marked retry_on_kill, alerts per
// function and shows on the ops pulse; edge functions log the x-run-id first; no DOM parser on Edge and no new self-invocation fan-out (d).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213043000_cf247_s1579_dr1_edge_invocations_harvest.sql', 'utf8')
const fns = fs.readdirSync('supabase/functions').filter((f) => fs.existsSync(`supabase/functions/${f}/index.ts`))

test('every nonce call has an x-run-id and a durable leased row; the harvest records outcomes and retries only marked functions', () => {
  expect(M).toContain("'x-run-id', v_run::text")
  expect(M).toContain('insert into pipeline.edge_invocations (request_id, run_id, function_name, mode, body, attempt, retry_of, lease_until)')
  expect(M).toContain("when r.got and (r.status_code = 546 or r.content ilike '%CPU Time exceeded%' or r.content ilike '%WORKER_RESOURCE_LIMIT%') then 'killed_by_runtime'")
  expect(M).toContain("else 'killed_by_runtime' end")  // no answer past the lease (C35)
  expect(M).toContain("not coalesce(nf.retry_on_kill, false)")
  expect(M).toContain("update pipeline.pilot_nonce_functions set retry_on_kill = true where function_name = 'coverage-sweep';")
  expect(M).toContain("'edge_runtime_killed'")
  expect(M).toContain("''edge_runtime'', security.edge_runtime_pulse_v1())")
  expect(M).toContain('create or replace view pipeline.edge_runtime_kills_v1')
  expect(M).toContain("insert into pipeline.automation_catalogue (jobname")
  expect(M).toContain("select cron.schedule('edge-response-harvest', '* * * * *'")
})

test('edge functions that take nonce calls log the x-run-id first', () => {
  for (const f of ['coverage-sweep', 'fee-schedule-etl', 'ondemand-crawl']) {
    expect(fs.readFileSync(`supabase/functions/${f}/index.ts`, 'utf8')).toContain(`Deno.serve(async (req) => { console.log(JSON.stringify({ run_id: req.headers.get("x-run-id"), fn: "${f}" }));`)
  }
})

test('no DOM parser on Edge; no new self-invocation fan-out (the one existing case is recorded debt)', () => {
  const DEBT = new Set(['layer1-operations-control'])  // DR-1 debt: continuation fetch to itself; scheduled job paused; moves to the container or a leased queue
  for (const f of fns) {
    const src = fs.readFileSync(`supabase/functions/${f}/index.ts`, 'utf8')
    expect(/from\s+["'][^"']*(linkedom|deno-dom)[^"']*["']|new\s+DOMParser\s*\(/.test(src), `${f}: full-DOM parsing on Edge`).toBe(false)
    const self = new RegExp(`fetch\\(\\s*\`[^\`]*/functions/v1/(\\$\\{FN\\}|${f})\\b`).test(src)
    if (!DEBT.has(f)) expect(self, `${f}: self-invocation fan-out`).toBe(false)
  }
})
