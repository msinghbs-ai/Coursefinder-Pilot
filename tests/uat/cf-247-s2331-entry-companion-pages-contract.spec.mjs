// Guards: CF-247 s2331 Entry-CompanionPages (COORD-S1 release 546): a university's companion pages may carry a course's entry requirement, by its own rule aer.companion_pages, under every check the bound page has
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const file = readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2331_entry_companion_pages.sql'))
const sql = readFileSync(`supabase/migrations/${file}`, 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')
const body = (name) => { const at = sql.indexOf(`function security.${name}(p_provider`); expect(at, name).toBeGreaterThan(-1); return sql.slice(at, sql.indexOf('$function$;', at)) }

test('the pages are the university\'s own rule, and only the key ships, no value', () => {
  expect(sql).toContain("('aer', 'companion_pages',")
  expect(body('entry_companion_copies_v1')).toContain("security.reader_rule_v1(p_provider, 'aer', 'companion_pages', null)")
  expect(code).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set_v1/)
})

test('a companion page is proved by its heading, never by a register code printed on it', () => {
  const b = body('entry_companion_basis_v1')
  for (const w of ['security.entry_companion_names_v1(v_out) is distinct from array[v_key]', "return 'name_and_own_code'", "when v_same = 1 then 'exact_name'", 'v_bound !~', 'i.fenced']) expect(b).toContain(w)
  expect(b).not.toMatch(/course_identity_v2|'codes'|cricos|registration/i)
})

test('the list of a university is worked out once in a transaction and only names copies', () => {
  const b = body('entry_companion_copies_v1')
  for (const w of ['a.entity_id = p_provider', 'a.valid_to is null or a.valid_to > now()', "set_config('cf.entry_companions', v_memo::text, true)", 'md5(v_rule::text)']) expect(b).toContain(w)
})

test('it comes beside the copies offered today: the bound page stays, the official link stays, a refused address stays out', () => {
  const b = body('entry_clause_copies_v1')
  for (const w of ['security.course_rank_copies_v1(p_provider, p_course, null)', 'exists (select 1 from s where s.is_bound)', "l.link_type in ('official_course', 'official')", 'not security.page_refused_v1(p_course, e.source_url)', 'select m.id, false,']) expect(b).toContain(w)
  expect(code).not.toMatch(/create or replace function security\.(course_rank_copies_v1|admit_now_entry_clause_proofs_v1|untether_entry_clause_requests_v1)/)
})

test('the copy check and the writer use the same proof, by one exact replacement each', () => {
  expect(sql).toContain("reason := 'COMPANION_NOT_THIS_COURSE'")
  expect(sql).toContain("v_basis := 'companion_' || security.entry_companion_basis_v1(c.provider_id, c.id, e.id)")
  expect(sql).toMatch(/length\(replace\(d, r\.a, ''\)\)\) \/ length\(r\.a\) <> 1 then raise exception/)
})

test('nothing is bound, dropped or scheduled, and the list is closed to callers', () => {
  expect(code).not.toMatch(/\b(drop|truncate|delete from|create temp|cron\.schedule)\b|course_page_rebind|update pipeline\.coverage_course_pages/i)
  expect(sql).toContain('security.entry_companion_copies_v1(uuid, uuid) from public, anon, authenticated')
})
