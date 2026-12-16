// Guards: CF-247 s1979 field-level fingerprint correction (Platform Admin 17 Dec 2026 07:32, P0 rapid delivery item 3; PC-PR-DELIVERY-20261217-01): a proof made before field fingerprints is judged by its own field's fingerprint, read from the snapshot the job was dispatched with, and only when that snapshot is the one the proof names
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217174600_cf247_s1979_field_fingerprint_legacy_proofs.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1979: guarded on the reviewed body; the field fingerprint comes only from the job\'s own snapshot that names the proof; every later check stays', () => {
  expect(MIG).toContain("<> '8249551391a48cfcf6761c99daeaf2ba' then")
  expect(CODE).toContain("where q.job_id = p_job and q.body->'settings'->'proof'->(p_provider::text)->>'rules_sha' = cur limit 1;")
  expect(CODE).toContain("security.d74_field_shas_v1(q.body->'settings'->'proof'->(p_provider::text))->>p_field")
  expect(CODE).toContain("if v_field_sha is not null and coalesce(security.d74_current_shas_v1(p_provider, p_year)->p_field ? v_field_sha, false) then cur := v_field_sha; end if;")
  // the original refusal stays after the derivation, so an underived or changed field is still rules_changed
  expect(CODE.indexOf("cur := v_field_sha")).toBeLessThan(CODE.indexOf("then return 'rules_changed'; end if;$n$"))
  expect(CODE).not.toMatch(/insert into catalogue|update catalogue|delete |drop |cron\.schedule|d74_build_declare/i)
})
