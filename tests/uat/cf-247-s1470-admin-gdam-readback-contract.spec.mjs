// Guards: PC-20261130-1621-ORDERED-OUTCOME (Platform Admin 30 Nov 2026 16:21, S1-API-Frontend-Delivery s1470): the s1406 admission read-back is shown inside the existing Data Delivery governed-intake panel through the existing Admin read (no new screen, tab, queue or API), keeping a registered module, a receipt, an admission and publication apart, with the provider switch, the course and the consumer document each shown with its own status
// Pure code contract: migration 20261203061000 and src/GovernedIntake.jsx.
import { test, expect } from '@playwright/test';
import fs from 'node:fs';

const M = fs.readFileSync('supabase/migrations/20261203061000_cf247_s1470_admin_gdam_readback_projection.sql', 'utf8');
const code = M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n');
const UI = fs.readFileSync('src/GovernedIntake.jsx', 'utf8');
const helper = code.slice(code.indexOf('create function security.gdam_readback_admin_v1'), code.indexOf('end $f$;', code.indexOf('create function security.gdam_readback_admin_v1')));

test('s1470: the existing Admin read gains one key, edited once and only when its live definition is the expected one', () => {
  expect(M).toMatch(/^-- Replaces: public\.admin_data_intake_status_v1/m);
  expect(M).toMatch(/^-- Retires: nothing/m);
  expect(code).toContain("'9d00ff6df14ac262e21da2a53908f186'");
  expect(code).toMatch(/does not occur exactly once/);
  expect(code).toContain("'readback', security.gdam_readback_admin_v1(), 'recent'");
  expect(code).toMatch(/post-check: the status read lost its grant/);
  expect(code).not.toMatch(/create (or replace )?function public\./);
});

test('s1470: the projection is read only, closed to every client role, and adds no table, job, setting or drop', () => {
  expect(code).toMatch(/revoke all on function security\.gdam_readback_admin_v1\(\) from public, anon, authenticated, service_role;/);
  expect(code).toMatch(/post-check: the read-back projection is open to a client role/);
  expect(helper).not.toMatch(/\b(insert into|update\s+\w+\.\w+\s+set|delete from|truncate)\b/i);
  expect(code).not.toMatch(/cron\.schedule|create table|platform_toolset_settings|^drop |drop (table|function|column)/im);
  expect(helper).toContain('security.gdam_admission_readback_v1(null, false)');
  expect(helper).toContain('security.gdam_admission_readback_v1(null, true)');
  expect(helper).toContain('security.gdam_l1_lineage_check_v1()');
});

test('s1470: registered modules, receipts, admissions and publication stay four separate facts in the read', () => {
  for (const k of ["'modules'", "'receipts'", "'native_receipts'", "'stages'", "'layer4'", "'traces'", "'lineage'"]) expect(helper).toContain(k);
  // the three publication statuses are carried separately, never merged into one
  for (const k of ["'provider_status', pr.publication_status", "'course_status', c.publication_status", "'document_status'"]) expect(helper).toContain(k);
  // a JSON null entry_rows (held and rejected receipts) is counted as 0, not measured as an array
  expect(helper).toMatch(/jsonb_typeof\(t->'entry_rows'\) = 'array'/);
});

test('s1470: the panel draws the read-back inside the same panel from the same read, with no typed figure and no write', () => {
  expect(UI).toContain("rpc('admin_data_intake_status_v1'");
  expect((UI.match(/rpc\('/g) || []).length).toBe(1);
  expect(UI).toContain('<ReadBack rb={o.readback}/>');
  for (const f of ['registered', 'receipts', 'admitted', 'published', 'lineage']) expect(UI).toContain(`data-dd-gdam-fact="${f}"`);
  for (const h of ['Provider switch', 'Consumer document', 'Layer 4']) expect(UI).toContain(`<th>${h}</th>`);
  expect(UI).toContain('data-dd-gdam-traces');
  // a missing key (before the migration is live) draws nothing; it never invents a figure
  expect(UI).toMatch(/if\(!rb\)return null/);
  expect(UI).not.toMatch(/\.(insert|update|delete|upsert)\(/);
});
