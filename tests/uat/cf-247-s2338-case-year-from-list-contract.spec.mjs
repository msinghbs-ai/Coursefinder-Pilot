// Guards: CF-247 s2338 Qualify-CaseYearFromList (COORD-S1 release 566, section 2): a test case of a page fee printed with no year takes its year from the university's registered fee list, by the writer's own check
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const file = readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2338_case_year_from_list.sql'))
const sql = readFileSync(`supabase/migrations/${file}`, 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')
const at = sql.indexOf('create function security.case_fee_year_from_list_v1(')
const fn = sql.slice(at, sql.indexOf('$function$;', at))

test('the list is asked by the writer\'s own check, for the one active course of the page', () => {
  expect(fn).toContain('security.fee_page_schedule_year_v1(p_provider, v_ids[1], v_year, v_amount)')
  expect(fn).toMatch(/cardinality\(v_ids\) <> 1 or not exists \(select 1 from catalogue\.courses co where co\.id = v_ids\[1\] and co\.provider_id = p_provider and co\.lifecycle_status = 'active'\)/)
})

test('it answers only for a fee_schedule reading and fails closed on every other gap', () => {
  expect(fn).toContain("p_output #>> '{fee,year_basis}' is distinct from 'fee_schedule' then return null")
  expect(fn).toContain("p_mapping #> '{fee,year_from_schedule}' is distinct from 'true'::jsonb")
  expect(fn).toContain("jsonb_typeof(p_proof #> '{checks,target_year}') is distinct from 'boolean'")
  expect(fn).toContain('coalesce(security.d74_quote_other_year_only_v1(v_quote, v_year), true)')
  expect(fn).toMatch(/fee_basis_family_v1\([\s\S]*?is distinct from 'annual'/)
})

test('a written fee proves its case only while its recorded proof, its list copy and the rule stand', () => {
  expect(fn).toContain("r ->> 'reason' = 'FIELD_ALREADY_FILLED' and not r ? 'schedule_key'")
  for (const s of ['f.id = p.fee_id', 'l.evidence_id = p.schedule_evidence_id', '? p.schedule_key, false)', 'o.id <> f.id']) expect(fn).toContain(s)
})

test('the verdict changes one check only, by exact replacements found once in the definition that was read', () => {
  expect(sql).toMatch(/length\(replace\(d, a\[i\], ''\)\)\) \/ length\(a\[i\]\) <> 1 then raise exception/)
  expect(sql).toContain("'8f871098c41f36626ad8d3969e9a4eac'")
  expect(code.match(/jsonb_set\(v_checks/g)).toHaveLength(1)
  expect(sql).toContain("jsonb_set(v_checks, '{target_year}', 'true'::jsonb)")
  expect(code).not.toMatch(/\b(drop|truncate|delete from|create temp|cron\.schedule|update )\b/i)
})

test('no year, amount, list or university is written in the engine', () => {
  expect(code.replace(/s2338|[0-9a-f]{32}/g, '')).not.toMatch(/\b20[2-9][0-9]\b|https?:|\.edu\b/)
  expect(sql).toContain('from public, anon, authenticated')
})

test('the two whole-course range rows ship empty', () => {
  expect(sql).toContain("'number', 'null'::jsonb, s.min_value, s.max_value, s.unit")
  expect(sql).toContain('not there, or not empty')
})
