// Guards: CF-247 s1988 Engine-ProviderEvidenceRebindIdentity (Platform Admin, approved by name 17 Dec 2026 18:59 AEDT): a university-filed stored copy proves a course only when owned by the university, read by a signed reading of the same bytes, and exactly one active course matches by CRICOS, own code or exact unique title; rebind v2 never un-reads a healthy binding
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217175400_cf247_s1988_provider_evidence_rebind_identity.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s1988: signed same-bytes reading, one course, three bases in order; guarded rebind edit; v2 keeps a healthy binding; no catalogue value', () => {
  expect(CODE).toContain('r.evidence_sha256 = e.content_hash')
  expect(CODE).toContain('i.result_reader_version = r.reader_version and i.fenced')
  expect(CODE).toContain("return query select v_ids[1], 'cricos_code'::text; return;")
  expect(CODE).toContain("return query select v_ids[1], 'own_code'::text; return;")
  expect(CODE).toContain("if cardinality(v_ids) = 1 then return query select v_ids[1], 'exact_title'::text; end if;")
  expect(MIG).toContain("<> '7eea56ae21b4141530c0e7085f3c8687' then")
  expect(CODE).toContain("raise exception using errcode = 'P0001', message = 'S1988_KEEP_HEALTHY'")
  expect(CODE).not.toMatch(/https?:\/\/[a-z]/i)
  expect(CODE).not.toMatch(/insert into|update catalogue|delete from|drop table|drop function|cron\.schedule/i)
  const fx = fs.readFileSync('tests/fixtures/s1988/provider-evidence-rebind-identity-sql-test.sql', 'utf8')
  expect(CODE).toContain("or (p_field = 'intakes' and identity.course_id is not null")
  expect(MIG).toContain("<> '8492d6c5fb3ef2fec0f8fe01b9a030b3' then")
  for (let n = 1; n <= 13; n++) expect(fx).toContain(`'PASS ${n} `)
})
