// Guards: CF-247 s2342 FeeSchedule-RegisterWithoutCricos, part (a) (COORD-S1 release 573 section 5): a fee list of another country's register is registered, read back and written; lists held today read as before
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const file = readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2342_fee_list_other_registers.sql'))
const sql = readFileSync(`supabase/migrations/${file}`, 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')
const body = (name) => { const at = sql.indexOf(`create or replace function security.${name}(`); expect(at, name).toBeGreaterThan(-1); return sql.slice(at, sql.indexOf('$function$;', at)) }
const edits = [...sql.slice(sql.indexOf('do $edit$')).matchAll(/\('([a-z_]+\.[a-z0-9_]+)\([^']*\)', \$x\$([\s\S]*?)\$x\$, \$x\$([\s\S]*?)\$x\$\)/g)].map((m) => ({ f: m[1], was: m[2], now: m[3] }))

test('no country, currency or university is named: register, currency and country are read', () => {
  const added = edits.map((e) => e.now.replace(e.was, '')).join('\n')
  expect(edits.length).toBeGreaterThan(40)
  expect(added.replace(/^\s*--.*$/gm, '')).not.toMatch(/'(AU|NZ|CA|AUD|NZD|CAD|nzqa|ircc_dli|mtcu)'/)
  expect(body('provider_register_schemes_v1')).toContain("s.kind = 'provider_registration' and s.status = 'active'")
  expect(body('fee_list_country_v1')).toContain('count(distinct p.id) = 1')
  for (const f of ['svc_fee_schedule_apply', 'svc_fee_schedule_apply_verified_v1', 'fee_schedule_source_register_v1']) expect(edits.some((e) => e.f.endsWith(`.${f}`) && e.now.includes('default_currency_code')), f).toBe(true)
})

test('a list held today keeps its form: the columns start off, and the worker sees the new parts only on a list that has them', () => {
  expect(code).toContain("add column if not exists provider_register text not null default 'cricos'")
  expect(code).toContain('add column if not exists rows_by_title boolean not null default false')
  const w = edits.find((e) => e.f === 'public.svc_fee_schedule_registrations_v2').now
  expect(w).toContain("'rowsByTitle', case when r.rows_by_title then true end")
  expect(w.match(/case when r\.provider_register <> 'cricos' then/g)?.length).toBe(3)
  expect(code).toContain("where r.provider_register <> 'cricos' or r.rows_by_title) then raise exception")
})

test('a row by name is proved on the list\'s own text, and every doubt holds it', () => {
  const b = body('fee_schedule_title_row_check_v1')
  for (const r of ['LIST_TEXT_NOT_READ', 'YEAR_COLUMN_NOT_NAMED', 'ROW_NOT_ONE_PRINTED_LINE', 'NAME_NOT_AT_ROW_START', 'WORDS_BESIDE_THE_AMOUNTS', 'HEADING_NOT_ABOVE_ROW', 'YEAR_COLUMN_NOT_ONE', 'CELLS_DO_NOT_MATCH_HEADING', 'AMOUNT_NOT_IN_YEAR_COLUMN']) expect(b).toContain(`'${r}'`)
  const v = edits.filter((e) => e.f.endsWith('.svc_fee_schedule_apply_verified_v1')).map((e) => e.now).join('\n')
  expect(v).toContain('security.fee_schedule_title_row_check_v1(v_list_text, reg.amount_header_quote, p_fee_year')
  expect(v).toContain("'NAME_ON_TWO_ROWS'")
  expect(v).toContain('r.evidence_sha256 = p_sha256')
  expect(v).toContain("'TITLE_LIST_FORM_NOT_BUILT'")
})

test('a title takes the parts aside that the university\'s rule names, on both sides, and stays unique', () => {
  const b = edits.filter((e) => e.f === 'security.fee_schedule_bind_v1').map((e) => e.now).join('\n')
  expect(b).toContain("security.reader_rule_v1(p_provider, 'all', 'identity_title_ignore_patterns', null)")
  expect(b).toContain('security.identity_title_strip_v1(p_title, v_ignore)')
  expect(b).toMatch(/identity_title_strip_v1\(c\.canonical_title, v_ignore\)[\s\S]*having count\(\*\) = 1/)
})

test('a course named by the binding must be an active course of the same university', () => {
  const r = edits.filter((e) => e.f === 'public.svc_coursefacts_apply_record').map((e) => e.now).join('\n')
  expect(r).toContain("c.id=(p_payload->>'bound_course_id')::uuid and c.provider_id=v_provider and c.lifecycle_status='active'")
})

test('the constraint is widened by the Platform Admin\'s paste only, and the test runs the same statement', () => {
  expect(code).not.toMatch(/drop constraint/i)
  const t = readFileSync('supabase/tests/s2342_fee_list_other_registers.sql', 'utf8')
  expect(t).toMatch(/drop constraint fee_schedule_registrations_provider_cricos_check, add constraint/)
  expect(t).toContain('a code of another register passed before the paste')
  expect(t).toContain('CF-DBTEST-PASSED')
})
