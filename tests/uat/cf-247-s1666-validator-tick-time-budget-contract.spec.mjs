// Guards: CF-247 s1666 (validator lane; G2; s1642): a validator tick starts another run only while the firing has spent less than validator_jobs.tick_seconds_max (labelled setting, 10 to 110 seconds, below the two-minute cron statement limit), and reports elapsed_ms and stopped_for; other stops unchanged; outside the validator md5; changed only by exact replacements of the live s1642 tick; nothing dropped or deleted
// CF-247 s1666. supabase/migrations/20261213106000_cf247_s1666_validator_tick_time_budget.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213106000_cf247_s1666_validator_tick_time_budget.sql', 'utf8')
const S1642 = fs.readFileSync('supabase/migrations/20261213095000_cf247_s1642_validator_standing_batch.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/s1666_validator_tick_time_budget.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const pairs = [...body.matchAll(/o := \$o\$([\s\S]*?)\$o\$;\s*n := \$n\$([\s\S]*?)\$n\$;/g)].map(m => ({ o: m[1], n: m[2] }))

test('checked against the live s1642 tick first; nothing dropped or deleted; no job or table', () => {
  expect(M).toContain("<> '17c65dae6aab8caf7c48c36a874523fb' then")
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_validator_tick_v1 as shipped by s1642/m)
  expect(M).toMatch(/^-- Retires: ticks that start runs regardless of the time already spent\./m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/cron\.schedule|create table|alter table|\bgrant\b/i)
  expect(body).toContain('revoke all on function security.pilot_write_validator_tick_v1(text) from public, anon, authenticated, service_role;')
})

test('G2: the time budget is a labelled setting below the cron limit, and not a validator.* key', () => {
  expect(body).toContain("values ('pipeline', 'validator_jobs.tick_seconds_max', 'Write validator: time a scheduled firing may spend starting runs',")
  expect(body).toContain("'number', to_jsonb(75), 10, 110, 'seconds', 1103, 'Job sizes',")
  expect('validator_jobs.tick_seconds_max'.startsWith('validator.')).toBe(false)
})

test('three exact replacements of s1642 text; a new run starts only inside the budget, and the tick reports it', () => {
  expect(pairs.length).toBe(3)
  for (const p of pairs) expect(S1642.includes(p.o), p.o.slice(0, 80)).toBe(true)
  expect(pairs[0].n).toContain("v_budget numeric := security.pipeline_num_v1('validator_jobs.tick_seconds_max', 75);")
  expect(pairs[1].n).toContain("if i > 1 and extract(epoch from (clock_timestamp() - v_t0)) >= v_budget then v_stop := 'time_budget'; exit; end if;")
  expect(pairs[2].n).toContain("'elapsed_ms', round(extract(epoch from (clock_timestamp() - v_t0)) * 1000), 'stopped_for', v_stop")
})

test('the integration fixture runs a tick with a small budget and checks it reports and keeps to it', () => {
  expect(T).toContain("r := security.pilot_write_validator_tick_v1('batch');")
  expect(T).toContain("r->>'stopped_for' is distinct from 'time_budget'")
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1666/)
})
