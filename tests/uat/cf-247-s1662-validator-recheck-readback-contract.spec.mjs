// Guards: CF-247 s1662 (validator lane; C58, R4): a recheck run calls the validator with the read-back allowed while validator.consumer_readbacks_per_run lasts, counts a deferred answer as deferred (not validated) and reports it, so it reconciles; changed only by exact replacements of the live s1621 run_v1; recover unchanged and never scheduled; the validator md5 is untouched; switches unchanged
// CF-247 s1662. supabase/migrations/20261213100200_cf247_s1662_validator_recheck_readback.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213100200_cf247_s1662_validator_recheck_readback.sql', 'utf8')
const S1621 = fs.readFileSync('supabase/migrations/20261213081000_cf247_s1621_validator_recovery_qualification_harness.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/s1662_validator_recheck_readback.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const pairs = [...body.matchAll(/o := \$o\$([\s\S]*?)\$o\$;\s*n := \$n\$([\s\S]*?)\$n\$;/g)].map(m => ({ o: m[1], n: m[2] }))

test('checked against the live s1621 run_v1 first; switches off; nothing dropped or deleted; owner-only execute', () => {
  expect(M).toContain("<> '7571ceef75258a842878fa7bb2d7311b' then")
  expect(M).toMatch(/^-- Replaces: security\.pilot_write_validator_run_v1 as shipped by s1621/m)
  expect(M).toMatch(/^-- Retires: recheck runs that defer every course receipt/m)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/cron\.schedule|platform_toolset_settings \(|alter table|\bgrant\b/i)
  expect(body).toContain('revoke all on function security.pilot_write_validator_run_v1(text, integer) from public, anon, authenticated, service_role;')
})

test('three exact replacements of s1621 text, each required once', () => {
  expect(pairs.length).toBe(3)
  for (const p of pairs) expect(S1621.includes(p.o), p.o.slice(0, 80)).toBe(true)
  expect((body.match(/not found once'; end if;/g) || []).length).toBe(3)
})

test('recheck reads back within the batch budget, and a deferred answer is deferred, not validated', () => {
  expect(pairs[0].n).toContain("v_cons_left int := security.pipeline_num_v1('validator.consumer_readbacks_per_run', 40)::int;")
  const c = pairs[1].n
  expect(c).toContain("w := case p_kind when 'recheck' then security.pilot_write_validate_v1(r.id, 0, v_cons_left > 0) else security.pilot_write_recover_v1(r.id) end;")
  expect(c).toContain("if coalesce((w->>'deferred')::boolean, false) then\n          v_def := v_def + 1;\n          continue;")
  expect(c).toContain("if p_kind = 'recheck' and jsonb_typeof(w->'consumer') = 'object' then v_cons_left := v_cons_left - 1; end if;")
  expect(pairs[2].n).toContain("jsonb_build_object('validated', v_validated, 'deferred', v_def, 'errors', v_err,")
})

test('the integration fixture proves a recheck run reconciles and the qualification still counts', () => {
  expect(T).toContain("r := security.pilot_write_validator_run_v1('recheck', 60);")
  expect(T).toContain("if r->>'state' is distinct from 'done' then")
  expect(T).toContain("q.validator_md5 = security.pilot_write_validator_md5_v1() and q.verdict = 'pass'")
  expect(T).toMatch(/raise exception 'CF-DBTEST-PASSED s1662/)
})
