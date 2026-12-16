// Guards: CF-247 s1973 Engine-ContainerExecutionBoundary slice ECB-1, d74-verified-intakes (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; 16:03): an empty intake candidate search is not repeated until a fields_v1 job finishes, a batch or judgement is written, or d74.intake_empty_rescan_minutes pass; read-backs still run every minute; no rule, proof, writer, build key or cron changes
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217172700_cf247_s1973_ecb1_intake_candidate_rest.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('ECB-1 intakes: an empty search rests until its inputs may have changed; guarded; a setting; read-backs first; build drift stays 0', () => {
  expect(MIG).toContain("<> 'cdb66672dc1c286dc6033d197ee39799' then raise exception")
  expect(CODE).toContain("security.pipeline_num_v1('d74.intake_empty_rescan_minutes', 10)")
  for (const s of ["j.route = 'fields_v1' and j.state = 'done' and j.finished_at >= last.started_at", "b.field = 'intakes' and b.created_at >= last.started_at", "jj.field = 'intakes' and jj.last_judged_at >= last.started_at"]) expect(CODE).toContain(s)
  expect(CODE).toContain("if (select count(*) from security.d74_build_drift_v1()) <> 0 then raise exception")
  expect(MIG).toMatch(/'d74\.intake_empty_rescan_minutes', [\s\S]*'number', to_jsonb\(10\), 1, 120, 'minutes'/)
  expect(CODE).not.toMatch(/admit_intake_candidates_v1\(integer|cron\.schedule|delete from|insert into pipeline\.(d74|reader)/i)
})
