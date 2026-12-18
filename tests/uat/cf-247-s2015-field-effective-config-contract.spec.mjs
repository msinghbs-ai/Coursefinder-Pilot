// Guards: CF-247 s2015 Engine-FieldScopedFingerprint (Platform Admin 17 Dec 23:13; P0 18 Dec 10:38; SS-Programme-Control Option 2 selective recovery 18 Dec 10:49): one effective configuration per course field (its module's active mapping content, never a newer draft or a version number, and its D74 field rules fingerprint) is used by the read contract, the partitioned read submission and the in-flight check; recovery seeds a field contract only from a verified equivalent completed receipt (same bytes, build, manifest mapping content and proof fingerprint), rereads changed keys and isolates keys it cannot compare; nothing is replayed in bulk
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217181400_cf247_s2015_field_effective_config.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s2015: the field configuration is content-based and active-only', () => {
  expect(CODE).toContain("encode(sha256(convert_to('field-v2|' || v_content || '|' || coalesce(v_fs, ''), 'UTF8')), 'hex')")
  expect(CODE).toContain('join pipeline.uni_adapter_mapping_versions v on (v.provider_id, v.version) = (s.provider_id, s.active_version)')
  expect(CODE).not.toMatch(/state in \('qualified'/)
  expect(CODE).toContain("coalesce(p_shas, security.d74_current_shas_v1(p_provider, p_year)) -> v_key ->> 0")
})

test('s2015: recovery seeds only verified equivalents, rereads changes, isolates the rest', () => {
  for (const o of ["'baseline_only'", "'changed'", "'await_comparable_evidence'", "'no_receipt'", "'SEEDED_EQUIVALENT'", "'AWAIT_COMPARABLE_EVIDENCE'"]) expect(CODE).toContain(o)
  expect(CODE).toContain("elsif v_man <> p_cfg->>'content_sha' then")
  expect(CODE).toContain("r.output->'d74_proof'->'field_shas'->>(p_cfg->>'d74_field')")
  expect(CODE).not.toMatch(/update pipeline\.gap_read_receipts/i)
})

test('s2015: guarded controller and settle edits partition reads and keep field contracts', () => {
  expect(CODE).toContain("'3e73c9c02c2d93761ef8ee0e3f670dbb'")
  expect(CODE).toContain("'11a8678de275cff39af0657e6422a88f'")
  expect(CODE).toContain('security.field_partition_mapping_v1(s.provider_id::uuid, s.part)')
  expect(CODE).toContain("every field contract this read serves")
  expect(CODE).toContain("security.field_effective_config_v1(rc.provider_id, rc.detail->''effective''->>''field'', rc.reporting_year)")
  expect(CODE).not.toMatch(/delete from|drop |cron\.schedule|insert into catalogue|https?:\/\//i)
})
