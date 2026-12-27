// Guards: CF-247 s2223 FeeSlot-NewestHeldCopy fix (COORD-S1 release 319 §2; SS-Programme-Control R318 HOLD; QA #2626): the fee-list writer compares only the exact international slot, an active row with no year counts as no matching year so the shared newest-copy test runs, and the supersede after a write keeps to the international slot.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2223_fee_slot_scope.sql; QA's offline contract is cf-247-untether-ondemand-fee-slot-scope-contract.spec.mjs.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228210_cf247_s2223_fee_slot_scope.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const cutList = (src) => { const i = src.indexOf('CREATE OR REPLACE FUNCTION public.svc_fee_schedule_apply('); return src.slice(i, src.indexOf('end $function$', i)) }
const list = cutList(sql)
const prior = fs.readFileSync('supabase/migrations/20261217228190_cf247_s2221_fee_slot_newest_held_copy.sql', 'utf8')
const priorList = cutList(prior)
const dbt = fs.readFileSync('supabase/tests/s2223_fee_slot_scope.sql', 'utf8')

test('housekeeping header, guarded body, post checks; nothing dropped, deleted or temporary; G3 untouched; only the fee-list writer', () => {
  expect(sql).toMatch(/^-- Replaces: the any-audience current-fee lookup, the unknown-year skip of the shared test/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$guard\$[\s\S]*3f315bd29d315e65a2443eb09fb1df60[\s\S]*end \$guard\$/)
  expect(body).toMatch(/do \$post\$[\s\S]*the fee-list writer is not the body written[\s\S]*the validator qualified set moved[\s\S]*the D74 build key moved[\s\S]*the active jobs moved[\s\S]*end \$post\$/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|view|trigger|column|constraint|index)\b|\btruncate\b|create\s+temp|create\s+table/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/cron\.schedule|platform_toolset_settings/)
  expect(body.match(/create or replace function/gi)).toHaveLength(1)
  // RULE 0 §5: no university, address, course code or amount added
  expect(list).not.toMatch(/https?:|swinburne|\b\d{6}[A-Z]\b|\b\d{4,}\.\d{2}\b/i)
})

test('the three changes, and nothing else in the writer body', () => {
  expect(list).toContain("f.fee_type='provider_current_tuition' and f.audience='international' and coalesce(f.status,'active')='active' order by f.fee_year desc nulls last limit 1) cur")
  expect(list).toContain("if not coalesce(r.cur is not null and (r.cur->>'fee_year')::int = p_fee_year, false) then")
  expect(list).not.toContain("if not (r.cur is not null and (r.cur->>'fee_year')::int = p_fee_year) then")
  expect(list).toMatch(/update catalogue\.course_fees f set status='superseded'[\s\S]*?f\.fee_type='provider_current_tuition' and f\.audience='international' and coalesce\(f\.status,'active'\)='active'/)
  // apart from those three lines (and their s2223 notes), the body is s2221's
  const norm = (s) => s.split('\n').map((x) => x.replace(/\s+--\s*s2223.*$/, '')).filter((x) => !/^\s*-- CF-247 s2223/.test(x))
    .map((x) => x.replace(" and f.audience='international'", '').replace("if not coalesce(r.cur is not null and (r.cur->>'fee_year')::int = p_fee_year, false) then",
      "if not (r.cur is not null and (r.cur->>'fee_year')::int = p_fee_year) then")).join('\n')
  expect(norm(list)).toBe(norm(priorList))
})

test('the protections still answer before the shared test, and the shared test before the write', () => {
  const at = ["'identity conflict (Layer 4): '", "'not bound'", "'listed twice with different fees'", "'newer fee year already current'",
              "'same fee year, different amount (Layer 4)'", 'v_hold:=security.fee_slot_newest_held_v1(r.course_id, p_fee_year,', 'public.svc_coursefacts_apply_record(']
    .map((s) => list.indexOf(s))
  for (let i = 0; i < at.length; i++) expect(at[i]).toBeGreaterThan(-1)
  for (let i = 1; i < at.length; i++) expect(at[i]).toBeGreaterThan(at[i - 1])
})

test('the rolled-back test covers both open paths with null-safe assertions and ends with the marker', () => {
  for (const k of ['(A)', '(B)', '(G1)', '(G2)', '(C)', 'CF-DBTEST-PASSED s2223', "audience = 'domestic'", 'fee_year = null', "'newer_copy_held'",
                   '149d76fc-913d-4cc2-843a-ce91c2152515', '7d2d7c04-6169-472d-aa08-1a1ced52cad6', 'public.svc_fee_schedule_apply('])
    expect(dbt).toContain(k)
  expect(dbt).toMatch(/\(ra->>'applied'\)::int is distinct from 0 or s->>'reason' is distinct from 'newer_copy_held'/)
  expect(dbt).toMatch(/\(rb->>'applied'\)::int is distinct from 0 or s->>'reason' is distinct from 'newer_copy_held'/)
  expect(dbt).not.toMatch(/create\s+temp/i)
})
