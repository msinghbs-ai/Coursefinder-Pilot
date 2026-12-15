// Guards: Engine-V74-ReaderAdmissionAlignment (Platform Admin by name, 15 Dec 2026 12:06 AEDT, PC-V74-20261215-01): A1 only the explicitly active mapping configuration is dispatched and written (module digests pinned; drafts and qualified-only versions never); A2 single-module writers check their own module.
// CF-247 s1959. supabase/migrations/20261217170300_cf247_s1959_v74_reader_admission_alignment.sql. Behaviour is shown on the disposable local rebuilds (admin evidence s1959); this spec holds the reviewed shape.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261217170300_cf247_s1959_v74_reader_admission_alignment.sql', 'utf8')

test('guarded forward migration: reviewed bodies, nothing dropped or deleted, no catalogue values', () => {
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).toMatch(/^-- Retires: /m)
  for (const md5 of ['fd8e54956558da4bcc371eb651cd0ae3', 'd2a9bfa4af6de3e8de1023036366527b', '3b1406091b1f70d55f89c531fb4cd6f9', 'f3f21fa4262f1667d0298e3d55dc63e4', '82e00cb5d7341a876355032de3e59e83', 'b8c78ad8b4f2893dd9c20cf790bc1a89', '72b5d0ddfe17297d45cfa86f446262bb'])
    expect(M).toContain(md5)
  expect(M).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(M).not.toMatch(/delete\s+from/i)
})

test('A1: the write gate and dispatch accept only the active version or the same module block', () => {
  expect(M).toContain('create or replace function security.d74_job_mapping_active_v1(')
  expect(M).toContain('create or replace function security.mapping_module_digest_v1(')
  expect(M).toContain('-- s1959: active only')
})

test('A2: the five single-module writers pass their module; the all-module rule stays the fallback', () => {
  expect(M).toContain('create or replace function security.d74_job_mapping_qualified_v1(p_provider uuid, p_job uuid, p_module text)')
  expect(M).toContain('else security.d74_job_mapping_qualified_v1(p_provider, p_job)')
  for (const call of ["security.d74_job_mapping_qualified_v1(p_provider,p_job,''fees'')", "security.d74_job_mapping_qualified_v1(p_provider,p_job,''intakes'')",
    "security.d74_job_mapping_qualified_v1(p_provider,p_job,''english'')", "security.d74_job_mapping_qualified_v1(uni.pid, cand.jid, ''intakes'')"])
    expect(M).toContain(call)
  expect(M).toContain("raise exception 's1961: % has the gate call % times, expected once'")
})
