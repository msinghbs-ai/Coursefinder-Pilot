// Guards: v7.2 PR-A A5 (Platform Admin approval by name 9 Dec 2026 17:45; 8 Dec rule: a fee period is never converted; D78 and C44 superseded): a fee printed per semester, session, trimester, term or course is stored with its own period as basis and its printed amount, in D74 and in fee lists; the v2 consumer shape is unchanged.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261214011100_cf247_pra_a4_a5_a11_fees_year_basis_skip.sql', 'utf8')
const ETL = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const fn = (name) => M.slice(M.indexOf(`create or replace function ${name}`), M.indexOf('$function$;', M.indexOf(`create or replace function ${name}`)))

test('fee_annualise_v1 keeps a per-period fee as printed and lists no period words', () => {
  const f = fn('security.fee_annualise_v1')
  expect(f).toContain("return jsonb_build_object('amount', p_amount, 'basis', v_period, 'rule', 'as_printed');")
  expect(f).not.toContain('per_period_x_periods')
  expect(f).not.toMatch(/p_amount \* /)
  expect(f).not.toMatch(/'(semester|session|trimester|term)'/)
  expect(M).toMatch(/^-- Retires: the per_period_x_periods conversion/m)
})

test('fee lists: a per-period registration is registered and applied with its printed period; no division by periods_per_year', () => {
  expect(M).toContain("$n$or coalesce(btrim(reg.fee_period),'')='' then")
  expect(M).toContain('security.fee_basis_family_v1(f.basis) is not distinct from security.fee_basis_family_v1(reg.fee_period) and f.amount=b.amount')
  expect(M).toContain("$n$'fee_basis',v_basis$n$")
  expect(M).toContain('$n$      x.amount printed_amount')
  expect(ETL).toContain('const period = sc.fee_period || "year";')
  expect(ETL).not.toMatch(/amount \* per\b/)
})

test('D74: the period is proved by reader rule rows (basis_patterns or period_patterns), banded by settings, and written as printed', () => {
  const p = fn('security.d74_fee_proofs_v2')
  expect(p).toContain("when not (f.fee_period_read = any (cfg.periods)) then 'FEE_BASIS_UNPROVED'")
  expect(p).toContain('security.d74_fee_period_proved_v1(p_provider,f.fee_period_read,f.quote,f.fee_period_quote)')
  expect(p).toContain('security.d74_fee_level_reason_v2(f.course_id,f.amount,f.fee_period_read)')
  expect(fn('security.d74_fee_period_proved_v1')).toContain("security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null)")
  expect(fn('security.d74_fee_level_reason_v2')).toContain("security.pipeline_num_v1('d74.fee_level.' || l.code || '.' || security.fee_basis_family_v1(p_period) || '.min', null)")
  expect(M).toContain("('fees', 'period_patterns', 'Fee period wording',")
  expect(M).toContain("select 'global', null, 'fees', 'period_patterns', '[]'::jsonb,")
  const b = fn('security.d74_fee_batch_v1')
  expect(b).toContain("'fee_year',p_year,'period',p.period,'currency_code','AUD',")
  expect(b).toContain("'fee_year',p_year,'period',sup.period,'currency_code'")
  expect(b).toContain('security.fee_annualise_v1(item.amount,item.period,null,(x->>\'course_years\')::numeric)')
  expect(b).not.toContain("'period','year'")
})

test('no catalogue value and no consumer object: no pattern list, amount or period phrase; v2 functions untouched', () => {
  expect(M).not.toMatch(/per\[\[:space:\]\]\+(semester|session|trimester)/)
  expect(M).not.toMatch(/create or replace function (public\.website_v2_|api\.|public\.website_edge_|public\.zoho_edge_)/)
  expect(M).not.toMatch(/alter table catalogue\.course_fees/)
})

test('live bodies are md5-checked; edit points exactly once; nothing dropped, deleted or scheduled', () => {
  for (const md of ['7a8d3b46f4d84b496f7fb339a40e98b3', '4b82be7648d220a4cd6c06a98bc2a618', '9e5166d4d84b13a8d701c5fb31217445',
    '3320ad5534aa133608e3e425e11c0226', '48df816a88b761f85f0ff528b9e5f302', '7f7603a87de17cf89409b4388c1c1487']) expect(M).toContain(`'${md}'`)
  expect(M).toContain("raise exception 'A5: an edit point of % is not found exactly once: %'")
  expect(M).not.toMatch(/\bdrop\s+(function|table)\b/i)
  expect(M).not.toMatch(/\bdelete\s+from\b/i)
  expect(M).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
