// Guards: CF-247 RULE 0.1 approval "v7.2 close: reader gaps and self-recovery" (Platform Admin, by name, in writing, 10 Dec 2026 07:52 AEDT), item 5, and RULE 0 item 7 (built for many countries): a reader rule may be set for one country (pipeline.reader_rules_country, scope "country"), read after the university's own value and before the global value (security.reader_rule_v1, reader_rule_in_mapping_v1); set through security.reader_rule_set_v2 / public.admin_reader_rule_set_v2 with the same checks and log; re-judgement keys see a country row; the entry minimum rules are read for each university (container jobs grouped, coverage-sweep groups); Configuration › Rules shows and sets country values from the live country list.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const M = fs.readFileSync('supabase/migrations/20261214110100_cf247_v72close_reader_rules_country_scope.sql', 'utf8')
const CS = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
const UI = fs.readFileSync('admin/src/screens/Rules.jsx', 'utf8')

test('a table beside reader_rules (the deploy refuses a dropped constraint); precedence provider, mapping, country, global', () => {
  expect(M).toContain('create table pipeline.reader_rules_country (')
  expect(M).toContain("create unique index reader_rules_country_one_active on pipeline.reader_rules_country (country_code, field, rule_key) where state = 'active';")
  expect(M).toContain('comment on table pipeline.reader_rules_country is')
  expect(M).toContain('alter table pipeline.reader_rules_country enable row level security;')
  const code = M.split('\n').filter((l) => !l.trim().startsWith('--')).join('\n')
  expect(code).not.toMatch(/drop constraint|alter table pipeline\.reader_rules\b/i)
  const country = M.indexOf("    security.reader_rule_country_v1(p_provider, p_field, p_key),\n    (select r.value from pipeline.reader_rules r\n      where r.scope = 'global'")
  expect(country).toBeGreaterThan(0)
  expect(M).toContain("      security.reader_rule_country_v1(p_provider, p_field, p_key),  -- v7.2 close item 5: the provider's country row before the global row")
  expect(M).toContain("and r.country_code = (select c.iso_alpha2 from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = p_provider)")
})

test('the route: country values written with checks, log, before, after and reverse; global and provider unchanged through v1', () => {
  expect(M).toContain("    return security.reader_rule_apply_v1(p_scope, p_provider, p_field, p_key, p_value, p_reason, p_actor);")
  expect(M).toContain("    return security.reader_rule_set_v1(p_scope, p_provider, p_field, p_key, p_value, p_reason);")
  expect(M).toContain("  if v_cc !~ '^[A-Z]{2}$' or not exists (select 1 from ref.countries c where c.iso_alpha2 = v_cc) then")
  expect(M).toContain("  if p_value is not null then perform security.reader_rule_check_v1(p_field, p_key, p_value, null);")
  expect(M).toContain("'reverse', jsonb_build_object('scope', 'country', 'country', v_cc, 'field', p_field, 'key', p_key, 'value', v_before),")
  expect(M).toContain("grant execute on function public.admin_reader_rule_set_v2(text, uuid, text, text, text, jsonb, text) to authenticated, service_role;")
  expect(M).toContain("  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule (Platform Admin)")
  // re-judgement keys: empty while a country has no row, so nothing is re-judged until a value is set
  expect(M).toContain("select coalesce(':country:' || md5(string_agg(")
  expect(M).toContain("      || security.reader_rules_country_fp_v1(p_provider, array[p_field,'all']),  -- v7.2 close item 5")
  expect(M).toContain("      || security.reader_rules_country_fp_v1(p_provider, array[p_field, 'all']),  -- v7.2 close item 5")
  expect(M).toContain("'country_choices', (select coalesce(jsonb_agg(jsonb_build_object('code', c.iso_alpha2, 'name', c.name) order by c.name), '[]'::jsonb)")
  // no country, pattern or value is written by the migration (the probe's own rows are rolled back)
  expect(M).toContain("raise exception using errcode = 'P0001', message = 'v7.2-close-item5-probe-ok';")
  expect(M).not.toMatch(/'(AU|NZ|CA|GB|US)'/)
  expect(M).not.toMatch(/ATAR/i)
})

test('entry minimum rules are read for each university: container jobs by rule set, coverage-sweep groups', async () => {
  expect(M).toContain("from (select s.ev, coalesce(security.reader_rule_v1(s.pid, 'aer', 'minimum_patterns', null), '[]'::jsonb) mp,")
  expect(M).toContain("    v_gset := v_settings || jsonb_build_object('minimum_patterns', g.mp, 'grade_scale_patterns', g.gp);")
  expect(M).toContain("'evidence_ids', to_jsonb(v_chunk), 'settings', v_gset,")
  expect(M).toContain("'provider_id', t.provider_id)  -- v7.2 close item 5")
  expect(CS).toContain('import { entryRulesByProvider } from "./entry-rules.ts";')
  expect(CS).toContain('const byEntryRules = entryRulesByProvider(async (p, k) => ((await rpc("svc_reader_rule_v1", { p_provider: p, p_provider_cricos: null, p_field: "aer", p_key: k })) as any)?.value ?? null);')
  expect(CS).toContain('await byEntryRules(items, (x) => x.provider_id, (group) => pool(group, 4, async (it) => {')
  expect(CS).toContain('await byEntryRules(items, (x: any) => x?.provider_id, (group) => pool(group, 2, async (it) => {')
  // grouping: each group runs after its own rules are set
  const { entryRulesByProvider } = await import(pathToFileURL('supabase/functions/coverage-sweep/entry-rules.ts').href)
  const cells = await import(pathToFileURL('supabase/functions/coverage-sweep/entry-cells.ts').href)
  const A = '11111111-1111-4111-8111-111111111111', B = '22222222-2222-4222-8222-222222222222'
  const asked = []
  const by = entryRulesByProvider(async (p, k) => { asked.push([p, k]); return k === 'minimum_patterns' ? (p === A ? ['rank=\\bX\\s*(\\d{2,3})'] : ['gpa=\\bGPA\\s*(\\d+(?:\\.\\d{1,2})?)']) : [] })
  const seen = []
  await by([{ id: 1, p: A }, { id: 2, p: B }, { id: 3, p: A }, { id: 4, p: 'not-a-uuid' }], (x) => x.p, async (group) => {
    seen.push([group.map((g) => g.id), cells.entryCellMinimum('X 95')?.scale ?? null, cells.entryCellMinimum('GPA 3.0')?.scale ?? null])
  })
  expect(seen).toEqual([[[1, 3], 'rank', null], [[2, 4], null, 'gpa']])
  expect(asked.filter(([, k]) => k === 'minimum_patterns').map(([p]) => p)).toEqual([A, B, null])
})

test('Configuration › Rules shows country values and sets one for a country from the live list, through the registered control', () => {
  expect(UI).toContain('<th>Countries with their own value</th>')
  expect(UI).toContain("if (scope === 'country') await rpc('admin_reader_rule_set_v2', { p_scope: 'country', p_provider: null, p_country: country,")
  expect(UI).toContain("const countryChoices = Array.isArray(read.data?.country_choices) ? read.data.country_choices : []")
  expect(UI).toContain('data-control="rules.set.country"')
  expect(UI).not.toMatch(/['"](AU|NZ|Australia)['"]/)
  expect(fs.readFileSync('admin/src/lib/controls.js', 'utf8')).toContain("{ id: 'rules.set.country', screen: 'rules', label: 'Save rule for a country',")
})
