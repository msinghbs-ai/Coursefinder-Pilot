// Guards: Platform Admin decision 30 Nov 2026 23:3x AEDT (Admin #1293 comment 7278535643, PC-20261130-PRODUCER-CAPABILITY-PROOF, S1-Build s1492): producer capabilities are listed, issued and revoked by the Platform Admin on Data Delivery › Governed intake › Producer access, through the existing issue and revoke functions, with the token shown once and never stored, and no token or hash ever read.
// Pure code contract: migration 20261207060000 and src/ProducerAccess.jsx (rendered by src/GovernedIntake.jsx for rank 6).
import { test, expect } from '@playwright/test';
import fs from 'node:fs';

const M = fs.readFileSync('supabase/migrations/20261207060000_cf247_s1492_producer_access_admin_read.sql', 'utf8');
const code = M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n');
const fn = code.slice(code.indexOf('create or replace function public.admin_data_intake_capabilities_v1'), code.indexOf('end $function$;'));
const UI = fs.readFileSync('src/ProducerAccess.jsx', 'utf8');
const GI = fs.readFileSync('src/GovernedIntake.jsx', 'utf8');

test('s1492: the read is the Platform Admin\'s only, read only, and never names a token or its hash', () => {
  expect(M).toMatch(/^-- Replaces: nothing/m);
  expect(M).toMatch(/^-- Retires: nothing/m);
  expect(fn).toMatch(/security\.current_role_rank\(\) < 6 then raise exception 'platform admin required' using errcode = '42501'/);
  expect(fn).not.toMatch(/token/i);
  expect(fn).not.toMatch(/\b(insert into|update\s+\w+\.\w+\s+set|delete from|truncate)\b/i);
  expect(code).toMatch(/revoke all on function public\.admin_data_intake_capabilities_v1\(text\) from public, anon;/);
  expect(code).toMatch(/post-check: the read answered without a signed-in Platform Admin/);
  expect(code).toMatch(/post-check: the consumer API moved/);
  expect(code).not.toMatch(/cron\.schedule|create table|platform_toolset_settings \(|^drop |drop (table|function|column)/im);
});

test('s1492: producers, domains, limits and providers come from the database; nothing is cut', () => {
  expect(fn).toContain("s.key = 'data_intake.producers'");
  expect(fn).toContain('security.structured_intake_domains_v1()');
  for (const k of ['data_intake.capability_max_hours', 'data_intake.capability_max_providers', 'data_intake.rotate_window_hours', 'data_intake.rotate_max_days']) expect(fn).toContain(`security.pipeline_num_v1('${k}'`);
  expect(fn).toMatch(/p\.lifecycle_status = 'active'\) z\) end/);
  expect(fn).not.toMatch(/\blimit\b/i);
  expect(UI).toContain("(d.producers||[]).map");
  expect(UI).toContain('(lk.countries||[]).map');
  expect(UI).not.toMatch(/\['(dot|s3-aer|s2-aer)'/);
});

test('s1492: issue and revoke go only through the existing functions, each with a reason', () => {
  expect(UI).toContain("'admin_data_intake_capability_issue_v3'");
  expect(UI).toContain("'admin_data_intake_capability_issue_v2'");
  expect(UI).toContain("rpc('admin_data_intake_capability_revoke_v1'");
  expect(UI).toContain("rpc('admin_data_intake_capabilities_v1'");
  expect(UI).toMatch(/f\.reason\.trim\(\)\.length>=8/);
  expect(UI).toMatch(/reason\.length<8/);
  expect(UI).not.toMatch(/\.from\(|\.(insert|update|delete|upsert)\(/);
  expect(UI).not.toMatch(/window\.(confirm|alert|prompt)\(/);
});

test('s1492: the token is shown once, kept only in memory and never stored or logged', () => {
  expect(UI).toContain('data-dd-producer-token');
  expect(UI).toMatch(/setIssued\(null\)/);
  expect(UI).not.toMatch(/localStorage|sessionStorage|indexedDB|console\.(log|info|warn)/);
  expect(UI).toMatch(/secret channel/);
});

test('s1492: the section is drawn inside the existing panel for the Platform Admin only', () => {
  expect(GI).toContain('{rank>=6&&<ProducerAccess rpc={rpc}/>}');
  expect(GI).toContain("import ProducerAccess from'./ProducerAccess'");
  expect((GI.match(/rpc\('/g) || []).length).toBe(1);
});
