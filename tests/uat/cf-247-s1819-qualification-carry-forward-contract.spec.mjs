// Guards: CF-247 s1819 (COORD-20261208-427 item 7; D53/D56 build confirmation; G1; G2): a qualification is carried to the confirmed intended reader build only when every sampled item has an identical result on that build for the same stored evidence, university and mapping version; the carried row is saved after the confirmation with the proof, logged, run by a catalogued rollup target with a batch setting; anything else is reported, never carried.
// CF-247 s1819. supabase/migrations/20261213249100_cf247_s1819_qualification_carry_forward.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213249100_cf247_s1819_qualification_carry_forward.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping: rollup target catalogued (G1), setting (G2), register rows, nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("values('mapping-carry-forward',null,'select security.mapping_qualification_carry_forward_v1()'")
  expect(body).toContain("values('mapping-carry-forward','Platform upkeep',25,")
  expect(body).toMatch(/\('pipeline','batch\.mapping_carry_forward','[^']+',\s*\n\s*'[^']+',\s*\n\s*'number','20',1,200,'versions',\d+,'D74','security\.mapping_qualification_carry_forward_v1/)
  expect(body).toContain("v_limit integer := greatest(1, coalesce(p_limit, security.pipeline_num_v1('batch.mapping_carry_forward', 20)::integer));")
  expect(body).toContain("('function', 'security.mapping_qualification_carry_forward_v1', 'L4 admit', 'Admission',")
})

test('only a confirmed intended build; only unchanged sample output for the same evidence, university and mapping version', () => {
  expect(body).toContain("if v_conf.id is null then return jsonb_build_object('held', 'BUILD_NOT_CONFIRMED', 'build', v_build); end if;")
  expect(body).toContain('where r1.evidence_id = q0.evidence_id and r1.route = q0.route and r1.evidence_sha256 is not distinct from q0.evidence_sha256')
  expect(body).toContain('and r1.status = \'ok\' and r1.reader_build = v_build')
  expect(body).toContain("where mp->>'provider_id' = c.provider_id::text and mp->>'mapping_version' = c.version::text)")
  expect(body).toContain("'why', 'items not yet read on the confirmed build'")
  expect(body).toContain("'why', 'output changed on the confirmed build: a new qualification is needed'")
  expect(body).toContain("coalesce((c.r->>'passed')::boolean, false) is not true")
})

test('the carried row is bound to the confirmed build with the proof, saved after the confirmation, and logged', () => {
  expect(body).toContain("values (c.provider_id, c.version, m, coalesce(c.r->>'baseline', 'carried'), v_job, v_build, v_settings,")
  expect(body).toContain("c.r || jsonb_build_object('carried_forward', jsonb_build_object('from_build', c.b0, 'from_job', c.r->>'job', 'to_build', v_build, 'to_jobs', v_jobs,")
  expect(body).toContain("'carry_forward');")
  expect(body).toContain("values ('mapping', 'qualification_carry_forward', c.provider_id::text || ':v' || c.version,")
})
