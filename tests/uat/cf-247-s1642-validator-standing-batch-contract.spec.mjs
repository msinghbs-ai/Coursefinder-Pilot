// Guards: CF-247 s1642 (COORD-20261205-129 (2); G1, G2): the write validator runs on two catalogued jobs (validator-batch every 15 minutes, validator-recheck hourly) whose commands carry no number; one firing makes up to validator_jobs.runs_per_tick runs and stops at a refused run (R1, R5) or when nothing is left; recover is never scheduled; the job size is not a validator.* key, so it never voids the validator's qualification; outcome rows only, switches unchanged
// CF-247 s1642. supabase/migrations/20261213095000_cf247_s1642_validator_standing_batch.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

// the s32 rule for a job command (copied, not imported: importing a spec registers its tests again)
const SETTING_CALL = /(pipeline_num_v1|scholarship_setting|fc_setting_num_v1)\('[^']+',\s*(\d+(\.\d+)?|null)\)/g
const fixedInJob = (cmd) => {
  const s = cmd.replace(/''/g, "'").replace(SETTING_CALL, 'S')
  return /\(\s*\d+\s*[,)]|,\s*\d+\s*\)/.test(s.replace(/'[^']*'/g, 'T')) || /"\w+"\s*:\s*\d/.test(s)
}

const M = fs.readFileSync('supabase/migrations/20261213095000_cf247_s1642_validator_standing_batch.sql', 'utf8')
const S1621 = fs.readFileSync('supabase/migrations/20261213081000_cf247_s1621_validator_recovery_qualification_harness.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const tick = body.slice(body.indexOf('create or replace function security.pilot_write_validator_tick_v1('), body.indexOf('$function$;', body.indexOf('as $function$')))

test('checked first: run_v1 is the s1621 definition, no validator job yet, switches off; nothing dropped or deleted; no existing function changed', () => {
  expect(M).toContain("<> '7571ceef75258a842878fa7bb2d7311b' then")
  expect(M).toContain("where jobname in ('validator-batch', 'validator-recheck')) then")
  expect(M).toContain("key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0'")
  expect(M).toMatch(/^-- Replaces: the hand-started validator batches/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/create table/i)
  expect((body.match(/create or replace function/g) || []).length).toBe(1)
  expect(body).not.toMatch(/update pipeline\.platform_toolset_settings/)
})

test('G1 and G2: both jobs are catalogued and their commands carry no number', () => {
  const jobs = [...body.matchAll(/select cron\.schedule\('([^']+)', '([^']+)', \$cmd\$(.*?)\$cmd\$\);/g)]
  expect(jobs.map(j => j[1])).toEqual(['validator-batch', 'validator-recheck'])
  expect(jobs[0][2]).toBe('7,22,37,52 * * * *')
  expect(jobs[1][2]).toBe('41 * * * *')
  for (const j of jobs) {
    expect(fixedInJob(j[3]), j[3]).toBe(false)
    expect(body).toMatch(new RegExp(`\\('${j[1]}', 'Platform upkeep', \\d+, '`))
  }
  expect(jobs[0][3]).toBe("select security.pilot_write_validator_tick_v1('batch');")
  expect(jobs[1][3]).toBe("select security.pilot_write_validator_tick_v1('recheck');")
  expect(body).toContain("j.command = 'select security.pilot_write_validator_tick_v1(''batch'');'")
})

test('a firing runs up to validator_jobs.runs_per_tick runs, stops at a refusal or when nothing is left, and never recovers', () => {
  expect(tick).toContain("v_n integer := greatest(security.pipeline_num_v1('validator_jobs.runs_per_tick', 3)::int, 1);")
  expect(tick).toContain("if p_kind is null or p_kind not in ('batch', 'recheck') then")
  expect(tick).toContain('r := security.pilot_write_validator_run_v1(p_kind);')
  expect(tick).toContain("exit when not coalesce((r->>'ok')::boolean, false);")
  expect(tick).toContain("exit when coalesce((r->>'validated')::int, 0) = 0 and coalesce((r->'result'->>'deferred')::int, 0) = 0;")
  expect(tick).not.toMatch(/recover|validator\.recovery_writes|unattended/)
  expect(body).toContain('revoke all on function security.pilot_write_validator_tick_v1(text) from public, anon, authenticated, service_role;')
  expect(body).not.toMatch(/\bgrant\b/i)
})

test('the job size is a setting outside the validator md5, and the post-check proves the qualification still holds', () => {
  expect(body).toContain("values ('pipeline', 'validator_jobs.runs_per_tick', 'Write validator: runs per scheduled firing',")
  expect(body).not.toMatch(/'validator\.[a-z_]+', 'Write validator/)
  const md5fn = S1621.slice(S1621.indexOf('create or replace function security.pilot_write_validator_md5_v1('))
  expect(md5fn).toContain("s.key like 'validator.%'")
  expect('validator_jobs.runs_per_tick'.startsWith('validator.')).toBe(false)
  expect(body).toContain("if security.pilot_write_validator_md5_v1() is distinct from (select q.validator_md5 from pipeline.pilot_write_validator_qualifications q")
})
