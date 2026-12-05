// Guards: CF-247 s1636 (COORD-20261205-113, lesson T6): a reader submission is never lost to a busy moment: submit keeps its dispatch in pipeline.reader_dispatch_queue and the catalogued every-minute job reader-dispatch sends it oldest first while reader slots are free (batch and timings are settings); no free slot is answered queued with nothing written; the kill switch makes work wait, not refused; the heartbeat records why it stops a job
// CF-247 s1636. supabase/migrations/20261213084000_cf247_s1636_reader_dispatch_queue.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213084000_cf247_s1636_reader_dispatch_queue.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1636/dispatch-tests.sql', 'utf8')
const tick = M.slice(M.indexOf('create or replace function security.reader_dispatch_tick_v1('), M.indexOf('end $function$;') + 15)

test('governance: three live definitions checked first; Replaces and Retires; table purpose; catalogued job; settings; nothing dropped', () => {
  for (const s of ["<> '9ef95a72ed40094291738464216736bd'", "<> '2f542f1ccc0f5fdf52a70b4158a49596'", "<> '45d11975430a40fda6427876d5c13ec3'"]) expect(M).toContain(s)
  expect(M).toMatch(/^-- Replaces: public\.svc_ondemand_submit_v1 \(md5 9ef95a72/m)
  expect(M).toMatch(/^-- Retires: the one-shot submit dispatch/m)
  expect(M).toMatch(/^comment on table pipeline\.reader_dispatch_queue is '.+';$/m)
  expect(M).toMatch(/insert into pipeline\.automation_catalogue \(jobname[^)]*\)\s*values \('reader-dispatch'/)
  for (const k of ['batch.reader_dispatch', 'reader.dispatch_wait_seconds', 'reader.dispatch_max_attempts']) expect(M).toMatch(new RegExp(`\\('pipeline', '${k.replace(/\./g, '\\.')}', '[^']+', '[^']+',\\s*'number'`))
  const code = M.replace(/\$[a-z0-9]*\$[\s\S]*?\$[a-z0-9]*\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('the job runs every minute and its command holds no number but the setting default (G2)', () => {
  expect(M).toContain("select cron.schedule('reader-dispatch', '* * * * *', $cmd$select security.reader_dispatch_tick_v1(security.pipeline_num_v1('batch.reader_dispatch', 16)::int);$cmd$);")
})

test('submit keeps its dispatch body in the queue and runs the dispatcher; it no longer sends the dispatch once', () => {
  expect(M).toContain("    perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'dispatch', 'job_id', v_job,")
  expect(M).toMatch(/insert into pipeline\.reader_dispatch_queue \(job_id, body\)\s+values \(v_job, jsonb_build_object\('action', 'dispatch', 'job_id', v_job, 'route', p_route, 'evidence_ids', to_jsonb\(v_chunk\),\s+'settings', v_settings, 'reader_version', v_ver, 'requested_by', 'ondemand-submit', 'reason', p_reason\)\)\s+on conflict \(job_id\) do nothing;/)
  expect(M).toContain("perform security.reader_dispatch_tick_v1(security.pipeline_num_v1('batch.reader_dispatch', 16)::int);  -- s1636")
})

test('the dispatcher: oldest first within free slots and the batch; settles, re-sends, gives up by setting; waits while the kill switch is off', () => {
  expect(tick).toContain("pg_advisory_xact_lock(hashtext('cf247 reader dispatch tick'))")
  expect(tick).toMatch(/set state = case when j\.state = 'refused' then 'refused' else 'opened' end/)
  expect(tick).toMatch(/state = case when q\.attempts >= v_max then 'failed' else 'queued' end\s+where q\.state = 'dispatched' and q\.dispatched_at < now\(\) - make_interval\(secs => v_wait\)/)
  expect(tick).toMatch(/if security\.pipeline_num_v1\('cloudflare_reader\.on', 0\) < 1 then[\s\S]*'off', true/)
  expect(tick).toContain('v_free := greatest(v_slots - v_busy - v_flight, 0);')
  expect(tick).toMatch(/order by q\.queued_at, q\.job_id limit least\(v_free, greatest\(coalesce\(p_batch, 0\), 0\)\) for update skip locked/)
  expect(tick).toContain("16)::int, 16));  -- fixed: the gateway lists 16 slots")
})

test('open: no free slot writes nothing and answers queued; heartbeat stop records its reason', () => {
  expect(M).toContain("    if v_slot is null then v_why := 'HELD:NO_SLOT'; end if;$o$;")
  expect(M).toContain("return jsonb_build_object('job_id', v_id, 'state', 'queued', 'refused', 'HELD:NO_SLOT', 'slot', null, 'claim', null, 'estimated_usd', 0);")
  for (const s of ["'heartbeat: the platform kill switch is off'", "'heartbeat: the worker claim is no longer held ('", "'heartbeat: the claim renewal was refused ('"]) expect(M).toContain(s)
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1636 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["'HELD:NO_SLOT'", 'reader.dispatch_max_attempts', "'heartbeat: the platform kill switch is off'", "c.jobname = 'reader-dispatch'"]) expect(CASES).toContain(s)
})
