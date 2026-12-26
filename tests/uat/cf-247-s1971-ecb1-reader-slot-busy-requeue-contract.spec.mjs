// Guards: CF-247 s1971 Engine-ContainerExecutionBoundary slice ECB-1 (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; COORD-S1 #3276, #3304; S2-Build-Reader #3274): the harvest does not count a probe or slot-busy answer as a failure; a reader gateway 409 (slot busy) puts the dispatch back in the existing dispatch queue as a new job (same items, settings, manifest, item inputs), once per job and at most reader.slot_busy_requeues_max times; the failed job keeps its receipt; nothing is deleted; no new queue, cron or writer
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217173200_cf247_s1971_ecb1_reader_slot_busy_requeue.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const EDGE = fs.readFileSync('supabase/functions/ondemand-reader-callback/index.ts', 'utf8')

test('ECB-1: a slot-busy dispatch goes back to the existing queue as a new job, once per job, within the setting; nothing deleted; no cron', () => {
  expect(CODE).toContain("if q.last_answer ? 'slot_busy_requeued_as' then return")
  expect(CODE).toContain("security.pipeline_num_v1('reader.slot_busy_requeues_max', 20)")
  expect(CODE).toContain("insert into pipeline.reader_dispatch_queue (job_id, body)")
  // every column copied, typed requested_fields re-pointed at the new job (SS-Programme-Control #3318); no fixed column list
  expect(CODE).toContain("select (jsonb_populate_record(null::pipeline.reader_job_manifests, v_m || jsonb_build_object('job_id', v_new, 'created_at', now()))).*;")
  expect(CODE).toContain("then e || jsonb_build_object('job_id', v_new) else e end")
  expect(CODE).not.toContain('insert into pipeline.reader_job_manifests (job_id, route')
  const FIX = fs.readFileSync('tests/fixtures/s1971/slot-busy-requeue-sql-test.sql', 'utf8')
  expect((FIX.match(/insert into s1971_out values \(\d/g) || []).length).toBe(13)
  expect(FIX).toContain("'[{\"job_id\":\"' || j1 || '\",\"evidence_id\":\"00000000-0000-4000-8000-0000000000e1\",\"variant\":\"international\",\"fields\":[\"fees\",\"intakes\"],\"target_year\":2027},'")
  // SS-Programme-Control #3336: a sibling item, both items' inputs and the sibling's existing outcome
  for (const s of ["all three items requested: three entries, each re-pointed to the new job", "every item''s inputs copied to the new job, evidence and input hashes unchanged",
                   "the sibling''s existing outcome under the old job is kept unchanged (item row and result)",
                   "the failed sibling''s outcome under the old job is kept: item failed, result failed with its error",
                   "the failed sibling''s field intent and input follow to the new job", "after the lost-answer retry: one new job only, the failed sibling once in it, no result under the new job"]) expect(FIX).toContain(s)
  expect(CODE).toContain("q.body || jsonb_build_object('job_id', v_new, 'slot_busy_retry_of', p_job, 'slot_busy_retries', v_n)")
  expect(CODE).toContain("j.state = 'failed'")
  expect(CODE).not.toMatch(/\bdelete\b|\bdrop\b|cron\.schedule|create table/i)
  expect(MIG).toMatch(/'number', to_jsonb\(20\), 0, 100, 'times'/)
})

test('ECB-1, the edge function: only a gateway 409 re-queues; only a confirmed re-queue is answered 200; an error, a refusal or the limit keeps a failure status; a failed settlement is a failure', () => {
  expect(EDGE).toMatch(/const VERSION = "ondemand-reader-callback-v1\.5\.([5-9]|[1-9]\d+)";/)  // s1977: v1.5.5 narrows the re-queue to the gateway's SLOT_BUSY (guard: s1977)
  expect(EDGE).toContain('if (r.status === 409) {')
  expect(EDGE).toContain('await c.rpc("svc_reader_job_slot_busy_v1", { p_job: g.job_id })')
  expect(EDGE).toContain('if (rq?.ok === true) return j({ ok: false, slot_busy: true, slot_busy_requeued: true, requeued: rq,')
  expect(EDGE).toContain('error: "SLOT_BUSY_REQUEUE_FAILED"')
  expect(EDGE).toContain('rq?.code === "REQUEUE_LIMIT" ? 429 : 502);')
  expect(EDGE).toContain('return j({ ok: false, error: "FINISH_FAILED"')
})

test('ECB-1 (c): the edge-call harvest counts a status probe answer or a slot-busy answer as completed, not failed; guarded on the reviewed body; no validator function touched (b)', () => {
  expect(MIG).toContain("<> '6edf9b5861e2edf85c69221cff9b1ba0' then raise exception")
  expect(MIG).toContain(`(r.content !~* '"ok"\\s*:\\s*false' or r.content ~ '"proof"\\s*:\\s*\\{' or r.content ~ '"slot_busy_requeued"\\s*:\\s*true') then 'completed'`)
  expect(CODE).not.toMatch(/pilot_write_validat/)
})

