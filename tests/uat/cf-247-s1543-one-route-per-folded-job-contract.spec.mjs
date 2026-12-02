// Guards: overnight build Stage 0 F1 and PC-20261202-2158-FOLD-RECURRENCE: a job a live lane or admission rule carries is never switched on as its own cron row by any path (Automations area and single resume refuse; lane fold-guard switches off any other), with a rolled-back negative proof; the audience-stamp pick is bounded
// CF-247 S1543. supabase/migrations/20261212068000_cf247_s1543_one_route_per_folded_job.sql, .github/workflows/deploy-edge-functions.yml
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261212068000_cf247_s1543_one_route_per_folded_job.sql', 'utf8')
const code = M.split('\n').filter(l => !l.trimStart().startsWith('--')).join('\n')
const W = fs.readFileSync('.github/workflows/deploy-edge-functions.yml', 'utf8')

test('Automations area and single resume refuse a dispatched job; the edit is md5-guarded', () => {
  expect(code).toContain("<> '116a1ed69647c05c05223c273cb96684' then")
  expect(code).toContain("and not (p_action='resume_area' and security.job_dispatched_v1(j2.jobname) is not null) loop")
  expect(code).toContain("if p_action = 'resume' and security.job_dispatched_v1(p_job) is not null then")
})

test('one guard switches off any dispatched cron row from every other path, as a lane (no cron), with a rolled-back negative proof', () => {
  expect(code).toContain('v_by := security.job_dispatched_v1(r.jobname);')
  expect(code).toContain('perform cron.alter_job(r.jobid, active := false);')
  expect(code).toContain("values ('fold-guard', 'worker_lane', 'fold-guard', 'select security.folded_cron_guard_v1()'")
  expect(code).not.toMatch(/cron\.schedule\(|\bdrop (table|function|view|index|schema|trigger)\b|delete from/i)
  expect(code).toContain("raise exception 's1543 post-check: the guard did not switch fee-reader off: %', r;")
})

test('the audience-stamp pick stops at its limit through an anti-join with no whole-set sort', () => {
  const f = code.slice(code.indexOf('create or replace function public.svc_audience_stamp_next_v1'), code.indexOf('-- 4. post-check'))
  expect(f).toContain('and not exists (select 1 from pipeline.evidence_audience_signals a where a.evidence_id = e.id and a.detector_version = p_detector_version)')
  expect(f).not.toMatch(/order by/i)
})

test('the temporary probe is on the fixed retired list with its recorded exception', () => {
  expect(W).toContain('tmp-fc-probe-20261202 ')
  expect(W).toContain("Platform Admin's exception")
})
