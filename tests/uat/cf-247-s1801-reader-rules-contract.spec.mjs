// Guards: Platform Admin 8 Dec 2026 06:36 "remove any hard coded rules from engine and make it the reader settings and rules" (CF-247 s1801, COORD-20261208-420, -422, -423): the reader's vocabularies (R1-R12, E1-E5) are reader rules in pipeline.reader_rules (provider row, then the mapping's rules block, then the global row), set with a reason and logged with the reverse; the proof functions hold no literal vocabulary; the seeds equal today's values; R10 and the English on_filled accept only hold; the proof checks themselves stay fixed
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213241000_cf247_s1801_reader_rules.sql', 'utf8')
const W = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const T = fs.readFileSync('tests/fixtures/s1801/s1801-tests.sql', 'utf8')
const body = (name) => {
  const i = M.indexOf(`create or replace function security.${name}(`)
  expect(i, name).toBeGreaterThan(-1)
  return M.slice(i, M.indexOf('$function$;', i))
}

test('the rules are data: one active value per scope, provider, field and key; read provider, mapping block, global, default; set with a reason and logged with the reverse', () => {
  expect(M).toContain('create table if not exists pipeline.reader_rules (')
  expect(M).toContain('create table if not exists pipeline.reader_rule_keys (')
  expect(M).toMatch(/comment on table pipeline\.reader_rules is/)
  expect(M).toMatch(/comment on table pipeline\.reader_rule_keys is/)
  expect(M).toContain("create unique index if not exists reader_rules_one_active on pipeline.reader_rules (scope, coalesce(provider_id, '00000000-0000-0000-0000-000000000000'::uuid), field, rule_key) where state = 'active';")
  const read = body('reader_rule_v1')
  const at = (s) => read.indexOf(s)
  expect(at("r.scope = 'provider' and r.provider_id = p_provider")).toBeGreaterThan(-1)
  expect(at("m.mapping -> 'rules' -> p_field -> p_key")).toBeGreaterThan(at("r.scope = 'provider' and r.provider_id = p_provider"))
  expect(at("r.scope = 'global' and r.field = p_field")).toBeGreaterThan(at("m.mapping -> 'rules' -> p_field -> p_key"))
  expect(at('p_default)')).toBeGreaterThan(at("r.scope = 'global' and r.field = p_field"))
  const apply = body('reader_rule_apply_v1')
  expect(apply).toContain("set state = 'retired', retired_at = now()")
  expect(apply).toContain("'reverse', jsonb_build_object(")
  expect(apply).toContain("values ('reader_rules',")
  expect(apply).toContain("if length(btrim(coalesce(p_reason, ''))) < 4 then raise exception")
  expect(body('reader_rule_set_v1')).toContain("if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin required'")
  // the screen (Settings › Toolsets & limits › Reader rules) applies through the same checks
  expect(M).toContain("('reader_rules', 'Reader rules (words, formats and routes the reader accepts)', 'platform'")
  expect(M).toContain('create or replace trigger reader_rule_screen_tg')
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\s/im)
  expect(M).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
})

test('the proof functions hold no literal vocabulary; every one is read from a rule, and the fixed checks stay', () => {
  const fee = body('d74_fee_proofs_v1'), intake = body('d74_intake_proofs_v1'), eng = body('d74_english_proofs_v1')
  for (const [name, src] of [['fees', fee], ['intakes', intake], ['english', eng]]) {
    for (const literal of [/USD\|NZD/, /eftsl/i, /studentType/, /'FMDD/, /\('year',\s*'annual'\)/, /\\mIELTS\\M/, /general training/, /english pathway/,
      /between 8 and 400/, /between 4 and 9/, /'\/'\|\|p_year/, /\\mA\[\$\]/]) expect(src, `${name}: ${literal}`).not.toMatch(literal)
    expect(src, name).toContain(`security.reader_rule_v1(p_provider, '${name}',`)
    // fixed checks, never switched off
    for (const fixed of ['RETAINED_HASH_MISMATCH', 'OFFICIAL_COURSE_BINDING_MISSING', 'INTERNATIONAL_VIEW_UNPROVED', 'QUOTE_NOT_ON_PAGE', 'DOMESTIC_VIEW_SELECTED'])
      expect(src, `${name}: ${fixed}`).toContain(fixed)
  }
  expect(fee).toContain("security.d74_fee_level_reason_v1(f.course_id,f.amount)")  // the level band stays
  expect(fee).toContain("'AUD_VALUE_NOT_IN_QUOTE'")
  expect(intake).toContain("cfg.campus_aliases->>lower(btrim(r.fact->>'campus'))")
  expect(body('d74_domestic_course_url_v1')).toContain('security.d74_domestic_course_url_v2(null, p_url)')
  expect(body('d74_domestic_course_url_v2')).toContain("security.reader_rule_v1(p_provider, 'all', 'domestic_view_patterns', null)")
})

test('the seeds equal today\'s values; R10, english.on_filled, band_detail and sources accept only today\'s path; R11 and R12 are read where they act', () => {
  for (const seed of [`('fees', 'allowed_periods', '["year", "annual"]'::jsonb)`, `('fees', 'basis_patterns', '["annual", "per[[:space:]]+year", "per[[:space:]]+eftsl"]'::jsonb)`,
    `('fees', 'foreign_currency_codes', '["USD", "NZD", "CAD", "SGD", "EUR", "GBP"]'::jsonb)`, `('fees', 'year_sources', '["quote"]'::jsonb)`,
    `('intakes', 'date_formats', '["FMDD FMMonth YYYY", "DD FMMonth YYYY", "FMMonth FMDD, YYYY", "FMDD Mon YYYY", "DD Mon YYYY"]'::jsonb)`,
    `('intakes', 'calendar_sources', '["approved_decision"]'::jsonb)`, `('english', 'year_sources', '["url_path"]'::jsonb)`, `('english', 'quote_len', '[8, 400]'::jsonb)`,
    `('english', 'overall_range', '[4, 9]'::jsonb)`, `('all', 'domestic_view_patterns', '["[?&]studentType=(dom|domestic)(&|$)"]'::jsonb)`,
    `('aer', 'layer4_decider', '"native_rules"'::jsonb)`, `('fees', 'schedule_routes', '["direct", "stored_capture", "firecrawl"]'::jsonb)`]) expect(M).toContain(seed)
  for (const only of [`'enum', '["hold"]'`, `'enum', '["lowest_only"]'`, `'enum_list', '["course_page"]'`, `'enum', '["platform_admin", "native_rules"]'`]) expect(M).toContain(only)
  // R12: who may decide AER items; R5: the batches record the year source
  expect(M).toContain("'aer', 'layer4_decider', null) #>> '{}' = 'native_rules') then raise exception")
  expect(M).toContain("security.d74_year_source_evidence_v1(p_provider,'fees',p_year,item.evidence_id,item.quote)")
  expect(M).toContain("security.d74_year_source_evidence_v1(p_provider,'intakes',p_year,item.evidence_id,item.quote)")
  // R11: fee-schedule-etl takes its routes in the rule's order
  expect(W).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(1[3-9]|[2-9][0-9])";/)  // s1819: v0.9.14 keeps the s1801 route order
  expect(W).toContain('c.rpc("svc_reader_rule_v1", {')
  expect(W).toContain('p_field: "fees", p_key: "schedule_routes"')
  expect(W).toContain('for (const route of routes) {')
  // the rehearsal compares the 10 most recent batches of each field before and after
  expect(T).toContain("'identical dispositions before and after for the 10 most recent batches of each field'")
})
