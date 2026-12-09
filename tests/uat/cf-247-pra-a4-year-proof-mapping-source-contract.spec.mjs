// Guards: v7.2 PR-A A4 (Platform Admin approval by name 9 Dec 2026 17:45; platform item P3): the D74 year proof can read the year source the university's mapping names (mapping_year_context, chosen by the reader rule fees.year_sources), with the reader job; no university, pattern or year is written into code.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const ALL = fs.readFileSync('supabase/migrations/20261214011100_cf247_pra_a4_a5_a11_fees_year_basis_skip.sql', 'utf8')
const M = ALL.slice(ALL.indexOf('-- ===== A4 '), ALL.indexOf('-- ===== A5 '))  // the A4 section of the combined migration
const A5 = fs.readFileSync('supabase/migrations/20261214011100_cf247_pra_a4_a5_a11_fees_year_basis_skip.sql', 'utf8')
const fn = (name) => M.slice(M.indexOf(`create or replace function ${name}`), M.indexOf('$function$;', M.indexOf(`create or replace function ${name}`)))

test('mapping_year_context is offered on the fees year source key, chosen per university by a rule row', () => {
  expect(M).toContain("set allowed = k.allowed || '[\"mapping_year_context\"]'::jsonb")
  expect(M).toContain("where k.field = 'fees' and k.rule_key = 'year_sources'")
  expect(M).not.toMatch(/insert into pipeline\.reader_rules/)
})

test('the mapping source reads the job manifest, else the active fees mapping, and proves only an entry naming {year}', () => {
  const f = fn('security.d74_mapping_year_context_v1')
  expect(f).toContain('from pipeline.reader_job_manifests m')
  expect(f).toContain("security.d74_active_mapping_v1(p_provider, 'fees') -> 'year_context'")
  expect(f).toContain("if position('{year}' in coalesce(x->>'re', '')) = 0 then continue; end if;")
  expect(f).toContain("replace(x->>'re', '{year}', p_year::text)")
  expect(f).toContain('exception when invalid_regular_expression then')
  expect(f).not.toMatch(/\b20[2-3][0-9]\b/)
})

test('v2 adds the source with the job; v1 keeps its shape and calls v2 with no job; the fee proof reads v2 with its job', () => {
  expect(fn('security.d74_year_source_v2')).toContain("when 'mapping_year_context' then p_job is not null and security.d74_mapping_year_context_v1(p_provider, p_job, p_year, p_url, p_printed)")
  expect(fn('security.d74_year_source_v1')).toContain('select security.d74_year_source_v2(p_provider, null, p_year, p_sources, p_quote, p_url, p_printed)')
  expect(M).toContain("v_new constant text := 'security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources,f.quote,f.source_url,f.printed)'")
  expect(A5).toContain('security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources,f.quote,f.source_url,f.printed) is null then \'TARGET_YEAR_UNPROVED\'')
  expect(A5).toContain("security.d74_year_source_evidence_v2(p_provider,p_job,'fees',p_year,item.evidence_id,item.quote)")
})

test('live bodies are md5-checked; nothing is dropped, deleted or scheduled', () => {
  expect(M).toContain("'d2a85633c84fc1bdf66c8ccd27b585ec'")
  expect(M).toContain("'48df816a88b761f85f0ff528b9e5f302'")
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).toMatch(/^-- Retires: /m)
  expect(M).not.toMatch(/\bdrop\s+(function|table)\b/i)
  expect(M).not.toMatch(/\bdelete\s+from\b/i)
  expect(M).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
