// Guards: COORD-S1 release 113 §1 (Engine-ReaderGateMaintenance, P0): a reader submission whose job never opens stops holding its pages - the
// submit drops NULL and repeated evidence ids; the dispatcher never sends a NULL id, keeps each send's request id, first send time and last
// answer, and fails a dispatch whose job has not opened within reader.dispatch_open_deadline_minutes of its first send (NO_READER_JOB), or at the
// send limit (MAX_ATTEMPTS); waiting for a first send never counts.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217197400_cf247_s2125_dispatch_orphan.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2125_dispatch_orphan.sql', 'utf8')

test('the open deadline is a setting with a label, range, unit and used_by (G2)', () => {
  expect(code).toContain("values ('pipeline', 'reader.dispatch_open_deadline_minutes', 'Reads: fail a sent read whose job has not opened after',")
  expect(code).toContain("'number', to_jsonb(20), 5, 720, 'minutes', 3815, 'CF-247 s2125 (release 113 §1)', 'Job sizes', 'security.reader_dispatch_tick_v1 (s2125)')")
  expect(code).toContain("security.pipeline_num_v1('reader.dispatch_open_deadline_minutes', 20)::int")
})

test('the submit drops NULL and repeated ids, edited against the definition it was read from', () => {
  expect(code).toContain("'3b1e8bc2db97743f277d15e994dbf7e9'")
  expect(code).toContain('v_ids := array(select u.x from unnest(p_evidence) with ordinality u(x, o) where u.x is not null group by u.x order by min(u.o));')
})

test('the dispatcher: no NULL id sent, answers kept, NO_READER_JOB after the deadline from the first send, MAX_ATTEMPTS at the limit', () => {
  expect(code).toContain("'9b99d85765125c22ac4244582a1e9d0c'")
  expect(code).toContain("where x <> 'null'::jsonb), '[]'::jsonb));")
  expect(code).toContain("v_req := pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', v_body);")
  expect(code).toContain("'first_sent_at', coalesce(last_answer ->> 'first_sent_at', now()::text))")
  expect(code).toContain("jsonb_build_object('http', h.status_code, 'answer', left(coalesce(h.content::text, h.error_msg, ''), 500))")
  expect(code).toContain("jsonb_build_object('failed', 'NO_READER_JOB', 'failed_at', now(), 'deadline_minutes', v_deadline, 'attempts', q.attempts)")
  expect(code).toContain("where q.state in ('queued', 'dispatched') and q.attempts >= 1")
  expect(code).toContain("and not exists (select 1 from pipeline.reader_jobs j where j.id = q.job_id);")
  expect(code).toContain("jsonb_build_object('failed', 'MAX_ATTEMPTS', 'failed_at', now(), 'attempts', q.attempts)")
  expect(code).not.toMatch(/revoke all on function security\.reader_dispatch_tick_v1/)
})

test('the rolled-back test covers every case and fails on a missing prerequisite', () => {
  for (const k of ["array[e, null, e]::uuid[]", "'(1) [e, NULL, e] is not one item: %'", "'(2) the sent body still carries a NULL id'",
    "'(3) the dispatched page is not held as queued: %'", "'(4) the last answer was not kept: % %'", "'(5) the unopened dispatch was not failed NO_READER_JOB: % % %'",
    "'(5) the page is still held after the failure: %'", "'(6) a dispatch waiting for its first send was failed'", "'(7) the send limit gave no reason: % %'",
    "'s2125-setup: ", 'CF-DBTEST-PASSED s2125'])
    expect(DBT).toContain(k)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
