// Guards: CF-247 s1792 (COORD-20261207-376, S1ADMINUI-20261207-001): contract C16, public.admin_currency_summary_v1 returns every field the new Admin's Maintenance & freshness screen reads (last_run_at, codes[].step, totals.open and by_code; provider.id, total, notes[].year, evidence.international_url at the declared view), keeps the s1790 fields, and stays a signed read only
// CF-247 s1792. supabase/migrations/20261213210100_cf247_s1792_currency_c16_shape.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213210100_cf247_s1792_currency_c16_shape.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const screen = fs.existsSync('admin/src/screens/Freshness.jsx') ? fs.readFileSync('admin/src/screens/Freshness.jsx', 'utf8') : ''

test('the summary carries the C16 fields the screen reads, beside the s1790 fields', () => {
  for (const k of ["'last_run_at'", "'step', k.engine_step", "'open', (select coalesce(sum(byc.k), 0) from byc)", "'by_code'", "'open_total'", "'yesterday'", "'queued'",
    "'engine_not_updating'", "'last_admission_at'", "'last_full_run'", "'opened_24h'", "'closed_24h'"]) expect(body).toContain(k)
  if (screen) for (const k of ['data.last_run_at', 'totals.open', 'totals.by_code']) expect(screen).toContain(k)
})

test('a university: provider id, total, notes with year and evidence at the declared international view, paged', () => {
  expect(body).toContain("'provider', (select jsonb_build_object('id', p.id, 'provider_id', p.id, 'name', p.display_name)")
  expect(body).toContain("'total', (select count(*) from cs)")
  expect(body).toContain("'year', (nn.detail->>'year')::int")
  expect(body).toContain("'international_url', case")
  expect(body).toContain("v_q := case when v_pv->>'type' = 'query' then nullif(btrim(ltrim(v_pv->>'query', '?')), '') end;")
  expect(body).toContain("when v_q is not null and v_q ~* '^[a-z0-9_.-]+=[a-z0-9_.-]+$'")
  expect(body).toContain('limit v_size offset (v_page - 1) * v_size')
})

test('same arguments and result type, pre-checked; signed Curator or higher; read only; nothing dropped (G3 untouched)', () => {
  expect(M).toContain("not like 'f7c0f011%' then raise exception 's1792 pre-check: currency summary'")
  expect(body).toContain('create or replace function public.admin_currency_summary_v1(p_country text default null, p_provider uuid default null, p_code text default null, p_page integer default 1)')
  expect(body).toContain("raise exception 'Signed Curator or higher required' using errcode = '42501';")
  expect(body).toContain('revoke all on function public.admin_currency_summary_v1(text, uuid, text, integer) from public, anon;')
  expect(body).not.toMatch(/\b(insert into|update|delete from) pipeline\.currency_notes/)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1/)
  expect(M).toMatch(/^-- Replaces: public\.admin_currency_summary_v1 \(f7c0f011…, s1790\)/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(M.replace(/\$(function|pre)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
