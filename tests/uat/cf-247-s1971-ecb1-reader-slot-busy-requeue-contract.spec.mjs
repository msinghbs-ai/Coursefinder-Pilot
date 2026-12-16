// Guards: CF-247 s1971 Engine-ContainerExecutionBoundary slice ECB-1 (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; COORD-S1 #3276, #3304; S2-Build-Reader #3274): the harvest does not count a probe or slot-busy answer as a failure; a reader gateway 409 (slot busy) puts the dispatch back in the existing dispatch queue as a new job (same items, settings, manifest, item inputs), once per job and at most reader.slot_busy_requeues_max times; the failed job keeps its receipt; nothing is deleted; no new queue, cron or writer
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217172000_cf247_s1971_ecb1_reader_slot_busy_requeue.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const EDGE = fs.readFileSync('supabase/functions/ondemand-reader-callback/index.ts', 'utf8')

test('ECB-1: a slot-busy dispatch goes back to the existing queue as a new job, once per job, within the setting; nothing deleted; no cron', () => {
  expect(CODE).toContain("if q.last_answer ? 'slot_busy_requeued_as' then return")
  expect(CODE).toContain("security.pipeline_num_v1('reader.slot_busy_requeues_max', 20)")
  expect(CODE).toContain("insert into pipeline.reader_dispatch_queue (job_id, body)")
  expect(CODE).toContain("q.body || jsonb_build_object('job_id', v_new, 'slot_busy_retry_of', p_job, 'slot_busy_retries', v_n)")
  expect(CODE).toContain("j.state = 'failed'")
  expect(CODE).not.toMatch(/\bdelete\b|\bdrop\b|cron\.schedule|create table/i)
  expect(MIG).toMatch(/'number', to_jsonb\(20\), 0, 100, 'times'/)
})

test('ECB-1, the edge function: only a gateway 409 re-queues; it is answered 200 with slot_busy, not counted as a failed call', () => {
  expect(EDGE).toContain('const VERSION = "ondemand-reader-callback-v1.5.4";')
  expect(EDGE).toContain('if (r.status === 409) {')
  expect(EDGE).toContain('await c.rpc("svc_reader_job_slot_busy_v1", { p_job: g.job_id })')
  expect(EDGE).toContain('return j({ ok: false, slot_busy: true, requeued: rq ?? null, job_id: g.job_id, slot: g.slot, items: signed.length, gateway: r.status, workerVersion: VERSION }, 200);')
})

test('ECB-1 (c): the edge-call harvest counts a status probe answer or a slot-busy answer as completed, not failed; guarded on the reviewed body; no validator function touched (b)', () => {
  expect(MIG).toContain("<> '6edf9b5861e2edf85c69221cff9b1ba0' then raise exception")
  expect(MIG).toContain(`(r.content !~* '"ok"\\s*:\\s*false' or r.content ~ '"(proof|slot_busy)"\\s*:') then 'completed'`)
  expect(CODE).not.toMatch(/pilot_write_validat/)
})

