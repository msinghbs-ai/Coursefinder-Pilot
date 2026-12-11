// Guards: Stop proving pages twice, container proof part (Platform Admin approval by name, 11 Dec 2026 18:40 AEDT, RULE 0.1: "use the reader container's proof once it matches the database on 20 jobs per field"; a job counts as covered only when every page D74 proves carries a container proof, and only jobs read on the current rules are compared)
// CF-247 s1899. supabase/migrations/20261215090000_cf247_s1899_container_proof_safe_switch.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261215090000_cf247_s1899_container_proof_safe_switch.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')

test('each live body is md5-guarded and edited in place once per edit, with the approval quoted', () => {
  const s = sql()
  for (const [sig, md5] of [
    ['security.d74_job_rules_v1(uuid,uuid,text,integer)', 'dd263d82930537b59087ac1ad43e10cb'],
    ['security.d74_proof_compare_tick_v1()', '88272b29df2db9d36aa7f9ca394e74b1'],
  ]) expect(s).toContain(`jsonb_build_object('fn', '${sig}', 'md5', '${md5}'`)
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 18:40 AEDT')
  expect(s).toContain('"Stop proving pages twice"')
  expect(s).toContain('is not found exactly once (% time(s))')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function)|truncate)\b/i)
  expect(s).not.toMatch(/https?:\/\//)                                            // RULE 0.5
  expect(s).not.toMatch(/cron\.|website_v2_|zoho_edge_/i)                          // G1, G3
})

test('coverage counts every page D74 proves for the provider, linked to it or on its own host', () => {
  const s = sql()
  expect(s).toContain("(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = p_provider\n      or security.provider_page_host_v1(p_provider, e.source_url) = 'own')")
})

test('only jobs read on the provider\'s current rules are compared; the comparison runs again; the switch is not made here', () => {
  const s = sql()
  expect(s).toContain('cur as materialized (select p.provider_id, security.d74_rules_sha_v1(p.provider_id, y) sha from (select distinct z.provider_id from z) p)')
  expect(s).toContain('select z.* from z join cur on cur.provider_id = z.provider_id and cur.sha = z.rules_sha')
  expect(s).toContain("where target_code = 'd74-proof-compare' and not enabled;")
  // d74.proof_source and d74-promote change only by setting, after a clean report
  expect(s).not.toMatch(/update\s+pipeline\.platform_toolset_settings/i)
  expect(s).not.toMatch(/target_code\s*=\s*'d74-promote'/)
})
