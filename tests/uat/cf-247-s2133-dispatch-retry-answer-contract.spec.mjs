// Guards: COORD-S1 release 116 item 3 (Engine-ReaderGateMaintenance; S3-Build QA HOLDs 1 and 2 on #2463, 21 Dec 2026 20:18:47;
// MARATHON-PLAN-22-23-DEC §4 item 5): a reader dispatch resend never inherits the previous send's answer and is marked answered only by its own
// answer; a dispatch failed MAX_ATTEMPTS at the send limit is counted failed, not requeued, with the reader on and off.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217198000_cf247_s2133_dispatch_retry_answer.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2133_dispatch_retry_answer.sql', 'utf8')

test('a request is marked answered only with its own answer, and a send starts with none (edited against the definition read)', () => {
  expect(code).toContain("'security.reader_dispatch_tick_v1(integer)'::regprocedure, '8c3748056d75033635febd8327d94615'")
  expect(code).toContain("'answered_request', q.last_answer ->> 'request_id')$nb$")
  expect(code).toContain("$oc$  update pipeline.reader_dispatch_queue q set last_answer = q.last_answer || jsonb_build_object('answered_request', q.last_answer ->> 'request_id')")
  expect(code).toContain("last_answer = (coalesce(last_answer, '{}'::jsonb) - 'http' - 'answer')")
  expect(code).toContain("|| case when last_answer ? 'http' then jsonb_build_object('previous_http', last_answer -> 'http') else '{}'::jsonb end")
})

test('the resend step counts by the state it leaves: requeued, or failed MAX_ATTEMPTS', () => {
  expect(code).toContain('returning q.state)')
  expect(code).toContain("select count(*) filter (where u.state = 'queued'), count(*) filter (where u.state = 'failed') into v_again, v_maxed from u;")
  expect(code).toContain('v_failed := v_failed + v_maxed;')
})

test('the rolled-back test covers every case and fails on a missing prerequisite', () => {
  for (const k of ["'(1) A''s answer was not kept with its own request: %'", "'(1) the resend B inherited A''s answer: %'",
    "'(1) B was marked answered before it answered: %'", "'(1) B''s own answer was not kept: %'",
    "'(2) the send limit was not counted failed with the reader on: % %'", "'(3) the send limit was not counted failed with the reader off: % %'",
    "'s2133-setup: ", 'CF-DBTEST-PASSED s2133'])
    expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
