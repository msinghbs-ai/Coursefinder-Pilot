// Guards: PC-20261130-1235-ALL-LANES and PC-20261130-1505-OUTCOME (S1-Build s1406, DW-19.N1 release 2): a native GDAM admission is proved from the database by read-only checks (Layer 1 register lineage, and each receipt traced from submitter and native module through the governed writer, Layer 4, canonical rows and the course document), never from a lane's report; no client role can run them.
// Pure code contract: migration 20261203030000.
import { test, expect } from '@playwright/test';
import fs from 'node:fs';

const M = fs.readFileSync('supabase/migrations/20261203030000_cf247_s1406_gdam_lineage_and_admission_readback.sql', 'utf8');
const code = M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n');
const fn = (name) => code.slice(code.indexOf(`create function security.${name}`), code.indexOf('end $f$;', code.indexOf(`create function security.${name}`)));

test('s1406: three read-only functions, closed to every client role, sample size a setting', () => {
  for (const f of ['gdam_l1_lineage_check_v1', 'gdam_admission_trace_v1', 'gdam_admission_readback_v1']) {
    const body = fn(f);
    expect(body, f).toContain('language plpgsql stable security definer');
    expect(body, f).not.toMatch(/\b(insert into|update [a-z]+\.|delete from)\b/i);
    expect(code).toMatch(new RegExp(`revoke all on function security\\.${f}\\([^)]*\\) from public, anon, authenticated, service_role;`));
  }
  expect(code).toContain("'gdam.readback_sample_rows'");
  expect(code).toMatch(/security\.pipeline_num_v1\('gdam\.readback_sample_rows', 20\)/);
});

test('s1406: L1 lineage covers source, same-source evidence, registered code, hash, snapshot and one current observation', () => {
  const b = fn('gdam_l1_lineage_check_v1');
  for (const k of ["'no_source'", "'no_evidence'", "'evidence_other_source'", "'no_course'", "'code_not_registered'", "'no_hash'", "'no_snapshot'", "status = 'current' group by 1, 2, 3 having count(*) > 1"]) expect(b).toContain(k);
});

test('s1406: a receipt trace names its stage from canonical rows and the consumer document, not from the receipt status alone', () => {
  const b = fn('gdam_admission_trace_v1');
  for (const k of ['pipeline.native_intake_modules', 'pipeline.layer4_review_items', 'catalogue.course_entry_requirements', 'catalogue.provider_entry_matrix', 'scholarship.scholarships', 'search.course_documents', 'pipeline.admin_control_events']) expect(b).toContain(k);
  expect(b).toContain("when v_published then 'published' when v_active then 'admitted'");
});

test('s1406: the post-check proves the read-back counts every receipt and the consumer API is unchanged', () => {
  expect(code).toContain("(r->>'receipts')::int <> (select count(*) from pipeline.structured_intake_items)");
  expect(code).toContain('security.consumer_api_check_v1()');
  expect(M).toMatch(/^-- Replaces: nothing$/m);
  expect(M).toMatch(/^-- Retires: nothing$/m);
});
