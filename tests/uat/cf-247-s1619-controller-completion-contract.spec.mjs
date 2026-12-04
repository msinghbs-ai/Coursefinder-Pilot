// Guards: CF-247 s1619 (COORD-20261204-119 item (4), PR-B; C23): a cycle is admitted only when every job has a complete receipt (otherwise held HELD:INCOMPLETE_RECEIPT before anything is admitted), every cohort key has a source outcome, every admitted course's refresh revision is acknowledged and read-back shows every value; one reader job can be stopped; a silent job is restarted a bounded number of times, then reported for a person (never stopped by the sweep), a stopped job's receipt is completed at once, and closed jobs still holding a claim get a stop-proof probe; C46: a cycle held for an unacknowledged revision is re-checked by every step and the sweep (its courses published again), continues once acknowledged and ends failed after the setting's hours; C47: a job refused at submit has a terminal receipt with its items recorded refused, and the keys behind it are reported held by outcome refused:<reason>
// CF-247 s1619. supabase/migrations/20261213078000_cf247_s1619_controller_completion.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213078000_cf247_s1619_controller_completion.sql', 'utf8')

test('the live definitions are checked first; s1618 must be applied; every replacement is found exactly once', () => {
  expect(M).toContain("<> 'c3632c6b5f873cd138133de014c0f6b7' then")
  expect(M).toContain("<> '17e01f5b2d7772979fe8df87192b170c' then")
  expect(M).toContain("<> '259e96ffbe7e2800f6f05df20edac989' then")
  expect(M).toContain("if to_regclass('pipeline.reader_job_receipts_v1') is null then raise exception")
  expect(M.match(/not found once'; end if;/g)).toHaveLength(6)
})

test('C23 receipts: an incomplete receipt (or a job id with no job) holds the cycle before anything is admitted', () => {
  const held = M.indexOf("'HELD:INCOMPLETE_RECEIPT (' || v_inc")
  const admitLoop = M.indexOf('-- s1619 (C23 source outcomes)')
  expect(held).toBeGreaterThan(0)
  expect(held).toBeLessThan(admitLoop)
  expect(M).toContain('from pipeline.reader_job_receipts_v1 r where r.job_id in (select (x #>> \'{}\')::uuid from jsonb_array_elements(cy.jobs) x);')
  expect(M).toContain("v_inc := v_inc + (jsonb_array_length(coalesce(cy.jobs, '[]'::jsonb)) - (v_rc->>'jobs')::int);")
})

test('C23 source outcomes, refresh revisions and read-back decide admitted or held, and their counts are in the report', () => {
  expect(M).toContain("when v_out < v_keys then 'HELD:SOURCE_OUTCOME_MISSING")
  expect(M).toContain("when v_puba < v_pubc then 'HELD:REVISION_UNACKNOWLEDGED")
  expect(M).toContain("v_stop := case when v_wrong > 0 then 'HELD:WRONG_WRITE")
  expect(M).toContain("'refused_keys', v_refkeys, 'passed', v_stop is null);")
  expect(M).toContain("set state = case when v_stop is null then 'admitted' else 'held' end")
  expect(M).toContain("'c23', v_c23, 'stop', v_stop")
})

test('one reader job can be stopped: marked stopped with its reason, the slot restarted so the container finishes it', () => {
  expect(M).toContain('create function security.reader_job_stop_v1(p_job uuid, p_reason text)')
  expect(M).toContain("if j.id is null or j.state not in ('open', 'running') then return jsonb_build_object('ok', false, 'code', 'JOB_NOT_LIVE'")
  expect(M).toContain("update pipeline.reader_jobs set state = 'stopped', stopped_reason = left(btrim(p_reason), 300) where id = p_job;")
  expect(M).toContain("svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'restart'")
  // review 5 Dec: a stopped container may never call finish, so the receipt is completed at once (s1618 finish; claim kept until the stop proof)
  expect(M).toContain('perform public.svc_reader_job_finish_v1(p_job, false, null, false);')
})

test('silent jobs: bounded restarts from settings, spaced by the silence window, then reported; stop-proof probes bounded; catalogued before scheduling', () => {
  for (const k of ['reader.silent_sweep_on', 'reader.silent_minutes', 'reader.silent_restarts_max', 'reader.stop_probe_batch']) {
    expect(M).toContain(`('pipeline', '${k}',`)
    expect(M).toContain(`security.pipeline_num_v1('${k}'`)
  }
  expect(M).toContain('if r.restarts < v_max then')
  expect(M).toContain('(j.restarted_at is null or j.restarted_at < now() - make_interval(mins => v_min::int))')
  // the sweep never stops a job itself: after its restarts a job is reported for a person
  expect(M).toContain("v_exhausted := v_exhausted || to_jsonb(r.id::text);")
  expect(M.slice(M.indexOf('create function security.reader_job_silent_sweep_v1'))).not.toContain('perform security.reader_job_stop_v1(')
  expect(M).toContain("jsonb_build_object('action', 'probe', 'job_id', r.id, 'slot', r.slot)")
  expect(M.indexOf("insert into pipeline.automation_catalogue (jobname")).toBeLessThan(M.indexOf("select cron.schedule('reader-silent-sweep'"))
  expect(M).toContain("$cmd$select security.reader_job_silent_sweep_v1();$cmd$")
})

test('C46: a cycle held for an unacknowledged revision is re-checked by every step and the sweep, published again, admitted once acknowledged, failed after the setting', () => {
  expect(M).toContain('create function security.mdg_cycle_revision_recheck_v1(p_cycle uuid)')
  expect(M).toContain("v_pub := security.gdam_publish_v1(r.courses, r.projection_contract, r.scope_key);")
  expect(M).toContain("security.pipeline_num_v1('mdg.revision_recheck_hours', 24)")
  expect(M).toContain("update pipeline.mdg_cycles set state = 'admitted',")
  expect(M).toContain("'stop', 'FAILED:REVISION_UNACKNOWLEDGED (' ||")
  // every step call and the sweep re-check
  expect(M).toContain("    perform security.mdg_cycle_revision_recheck_v1(p_cycle);")
  expect(M).toContain("v_rechecks := v_rechecks || jsonb_build_array(security.mdg_cycle_revision_recheck_v1(r.id));")
})

test('C47: a refused job has a terminal receipt; the keys behind it are reported held by refusal reason', () => {
  expect(M).toContain('create function security.reader_job_refused_receipt_v1(p_job uuid)')
  expect(M).toContain("select p_job, ev.id, j.route, 'none', 'new', 'refused', 'missing', coalesce(j.refused, 'refused')")
  expect(M).toContain("if v_why is not null then perform security.reader_job_refused_receipt_v1(v_id); end if;")
  expect(M).toContain("count(i.job_id) filter (where i.refused is not null) recorded_refused")
  expect(M).toContain("select 'refused:' || coalesce(j.refused, 'unknown') outcome")
})
