// Guards: CF-247 s1973 Engine-ContainerExecutionBoundary slice ECB-1, d74-verified-intakes (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; 16:03): an empty intake candidate search is not repeated until a fields_v1 job finishes, a batch or judgement is written, or d74.intake_empty_rescan_minutes pass; read-backs still run every minute; no rule, proof, writer, build key or cron changes
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217173300_cf247_s1973_ecb1_intake_candidate_rest.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('ECB-1 intakes: an empty search rests until its inputs may have changed; guarded; a setting; read-backs first; build drift stays 0', () => {
  expect(MIG).toContain("<> 'cdb66672dc1c286dc6033d197ee39799' then raise exception")
  expect(CODE).toContain("security.pipeline_num_v1('d74.intake_empty_rescan_minutes', 10)")
  for (const s of ["j.route = 'fields_v1' and j.state = 'done' and j.finished_at >= last.started_at", "b.field = 'intakes' and b.created_at >= last.started_at", "jj.field = 'intakes' and jj.last_judged_at >= last.started_at"]) expect(CODE).toContain(s)
  expect(CODE).toContain("if (select count(*) from security.d74_build_drift_v1()) <> 0 then raise exception")
  expect(MIG).toMatch(/'d74\.intake_empty_rescan_minutes', [\s\S]*'number', to_jsonb\(10\), 1, 120, 'minutes'/)
  expect(CODE).not.toMatch(/admit_intake_candidates_v1\(integer|cron\.schedule|delete from|insert into pipeline\.(d74|reader)/i)
})

test('the rest is executed: rested, four ways to wake, other routes and fields do not wake it, read-backs still run (SS-Programme-Control #3333, #3336)', () => {
  const FIX = fs.readFileSync('tests/fixtures/s1973/intake-rest-sql-test.sql', 'utf8')
  expect((FIX.match(/insert into s1973_out values \(\d/g) || []).length).toBe(8)
  for (const s of ["an empty search a minute ago, nothing changed: rested", "while rested, the pending intake batch is still read back (its id in checked)", "a reader job finished since: searched",
                   "an intake batch written since: searched", "an intake judgement written since: searched", "the rest ran out (setting + 1 minute): searched",
                   "the last search found work: searched", "another route''s job or another field''s batch: still rested"]) expect(FIX).toContain(s)
  expect(FIX).toContain('rollback;')
})

test('a searched answer is the search itself, never an early busy or held return (SS-Programme-Control #3340)', () => {
  const FIX = fs.readFileSync('tests/fixtures/s1973/intake-rest-sql-test.sql', 'utf8')
  expect((FIX.match(/r \? 'jobs' and not r \? 'rested' and not r \? 'busy' and not r \? 'status'/g) || []).length).toBe(5)
  expect(FIX).toContain("exists (select 1 from jsonb_array_elements(r->'checked') c where c->>'batch' = pb::text)")
})
