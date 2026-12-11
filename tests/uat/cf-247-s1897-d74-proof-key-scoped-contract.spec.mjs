// Guards: Stop proving pages twice, proof key part (Platform Admin approval by name, 11 Dec 2026 18:40 AEDT, RULE 0.1: "key proofs to what they depend on"; a D74 page proof stays valid while its page, kind, year, its own prover code, the settings and reader rules it reads for its field and provider, and this provider's mapping and calendar are unchanged)
// CF-247 s1897. supabase/migrations/20261215070000_cf247_s1897_d74_proof_key_scoped.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261215070000_cf247_s1897_d74_proof_key_scoped.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')

test('every replaced function is md5-guarded, edited in place once per edit, with the approval quoted', () => {
  const s = sql()
  for (const [sig, md5] of [
    ['security.d74_proof_checkpoint_v1(uuid,uuid,text,integer)', '88661aa4bf8159de2637a7502cb68e54'],
    ['security.d74_proof_ready_v1(uuid,uuid,text,integer)', '102aeca6c7149ba14923ac09596733b6'],
    ['security.d74_proof_claim_v1(uuid,uuid,text,integer)', 'b3df01ebe05fbd91101ab76a0341ae8b'],
    ['security.d74_proof_prove_v1()', '3f872607a6b1ff5f1cc683d33800b9cf'],
  ]) expect(s).toContain(`jsonb_build_object('fn', '${sig}', 'md5', '${md5}'`)
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 18:40 AEDT')
  expect(s).toContain('"Stop proving pages twice"')
  expect(s).toContain('is not found exactly once (% time(s))')
  expect(s).toContain("or position('d74_job_inputs_key_v1' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) > 0")
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function)|truncate)\b/i)
  expect(s).not.toMatch(/https?:\/\//)                                            // RULE 0.5: no catalogue value
  expect(s).not.toMatch(/cron\.|website_v2_|zoho_edge_/i)                          // G1, G3
})

test('the proof key reads only what that proof reads: its own prover code, the settings that code reads, its field rules for this provider', () => {
  const s = sql()
  // code: walked from the kind's prover through the live function bodies, not every d74_* function
  for (const root of ['security.d74_fee_proofs_v2(uuid,uuid,integer)', 'security.d74_english_proofs_v2(uuid,uuid,integer)',
    'security.d74_english_test_proofs_v1(uuid,uuid,integer)', 'security.d74_intake_proofs_v1(uuid,uuid,integer)']) expect(s).toContain(`'${root}'`)
  expect(s).toContain("regexp_matches(p.prosrc, '\\m(security|public|pipeline)\\.([a-z0-9_]+)\\s*\\(', 'g')")
  const parts = s.slice(s.indexOf('create or replace function security.d74_proof_key_parts_v1'), s.indexOf("comment on function security.d74_proof_key_parts_v1"))
  expect(parts).not.toContain('d74_build_key_v1')                                 // not every d74_* function
  expect(parts).not.toContain('d74_judgement_settings_fp_v1')                     // not every d74.* setting
  // settings: the literal keys the code reads, a key followed by || is a prefix
  expect(s).toContain("regexp_matches(v_src, 'pipeline_num_v1\\(\\s*''([^'']+)''(\\s*\\|\\|)?', 'g')")
  expect(s).toContain("(s.key = k.k or (k.pre and left(s.key, length(k.k)) = k.k))")
  // reader rules: active rows of the kind's field and 'all', this provider's own rows and the global rows it falls back to
  expect(s).toContain("r.state = 'active' and r.field in (v_field, 'all')")
  expect(s).toContain("(r.scope = 'provider' and r.provider_id = p_provider)")
  expect(s).toContain("or (r.scope = 'global' and not exists (select from pipeline.reader_rules o")
  // every caller of the checkpoint key moves to it; judgement keys stay
  expect(s).toContain("security.d74_proof_key_v1(p_provider, p_kind, p_year) inputs_key)")
  expect(s).toContain("k.inputs_keys->>kd.kind")
  expect(s).toContain("v_kkeys->>kd.kind")
  expect(s).toContain("v_key text := security.d74_proof_field_key_v1(p_provider, p_field, p_year);")
  expect(s).toContain("pg.evidence_id, pg.sha, v_kkey, coalesce(s.proof_rows")
  expect(s).not.toMatch(/create or replace function security\.d74_job_inputs_key_v1/)
})

test('no re-proof wave from the release, and the self-test is rolled back inside the migration', () => {
  const s = sql()
  // valid proofs and open claims are read under the old key before any function changes, then stored under the new key
  expect(s.indexOf('create temp table s1897_carry')).toBeLessThan(s.indexOf('create or replace function security.d74_proof_key_parts_v1'))
  expect(s).toContain('and ck.inputs_key = ok.old_key')
  expect(s).toContain('on conflict (job_id, kind, reporting_year, evidence_id, evidence_sha256, inputs_key) do nothing;')
  expect(s).toContain("update pipeline.d74_proof_claims k set inputs_key = nk.new_key")
  expect(s).toContain("and c.state = 'claimed' for update skip locked);")             // never waits on a claim the prover holds
  expect(s).toContain('create temp table s1897_build on commit drop as select security.d74_build_key_v1() build;')  // read once, not per row
  // the self-test: a non-proof D74 function keeps the proof keys; a provider fee rule changes only that provider's fee proof key
  expect(s).toContain("execute 'create function security.d74_s1897_selftest_v1() returns integer language sql as ''select 1''';")
  expect(s).toContain("if f1b <> f1 or e1b <> e1 or f2b <> f2 then raise exception 's1897 self-test: a non-proof D74 function changed a proof key'")
  expect(s).toContain("if f1c = f1 then raise exception 's1897 self-test: a provider fee rule did not change its fee proof key'")
  expect(s).toContain("if e1c <> e1 or f2c <> f2 then raise exception")
  expect(s).toContain("raise exception using errcode = 'P0001', message = 'S1897_SELFTEST_ROLLBACK';")
  expect(s).toContain("if sqlerrm <> 'S1897_SELFTEST_ROLLBACK' then raise; end if;")
})
