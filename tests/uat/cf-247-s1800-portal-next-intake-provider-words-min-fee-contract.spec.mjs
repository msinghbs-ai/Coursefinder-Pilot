// Guards: CF-247 s1800 (Platform Admin 8 Dec 2026 06:32; Portal feedback Wave 3 item c FB-8A.04, FB-11D.C13-01 to C16-01, FB-11D.C14-01): a course's next intake is the earliest by date with month-only intakes at their next occurrence (search cards, Saved and Compare, proposal snapshot); a provider name typed without its small words is that provider; "over N" is a minimum annual fee. Guarded in-place edits of the live bodies only
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261213240000_cf247_s1800_portal_next_intake_provider_words_min_fee.sql', 'utf8')
const S1511 = fs.readFileSync('supabase/migrations/20261210120000_cf247_s1511_portal_search_v2_restore_s1505.sql', 'utf8')
const S1797 = fs.readFileSync('supabase/migrations/20261213237500_cf247_s1797_portal_search_exact_title_with_provider.sql', 'utf8')

// the live search body as s1797 left it: the s1511 body with the s1797 edits applied
function liveSearchBody() {
  const a = S1511.indexOf('as $function$') + 'as $function$'.length
  let body = S1511.slice(a, S1511.indexOf('$function$', a))
  for (let k = 1; k <= 8; k++) {
    const o = new RegExp(`r${k}_old constant text := \\$o\\$([\\s\\S]*?)\\$o\\$;`).exec(S1797)[1]
    const n = new RegExp(`r${k}_new constant text := \\$o\\$([\\s\\S]*?)\\$o\\$;`).exec(S1797)[1]
    body = body.replace(o, () => n)  // a function, so "$" in the new text is taken as written
  }
  return body
}
const searchEdits = () => {
  const part = SQL.slice(SQL.indexOf("d := pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure);"))
  return [...part.matchAll(/o := \$e\$([\s\S]*?)\$e\$; n := \$e\$([\s\S]*?)\$e\$;/g)].map(m => ({ o: m[1], n: m[2] }))
}

test('s1800: guarded by the four live bodies and the consumer API baseline; nothing dropped', () => {
  for (const md5 of ['eff2a0e9115f21b3eafb240533ea242f', '89859aa8fcd3aec935aba2f19759f949', '26525dd06ec572f0e5b60b446d6dfd9d', '552bed44c973dbf0a002b3bfbb52f76e']) expect(SQL).toContain(`<> '${md5}'`)
  expect(SQL).toContain('security.consumer_api_check_v1()')
  expect(SQL).toMatch(/-- Replaces: catalogue\.portal_course_search_v2 as left by 20261213237500[\s\S]*?\n-- Retires: nothing/)
  expect(SQL.replace(/\$e\$[\s\S]*?\$e\$/g, '')).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(SQL).toMatch(/post-check: the new search body is not the expected s1800 body/)
})

test('s1800: every search edit is in the live (s1797) body exactly once', () => {
  const body = liveSearchBody()
  const edits = searchEdits()
  expect(edits).toHaveLength(16)
  for (const e of edits) expect(body.split(e.o).length - 1, e.o.slice(0, 80)).toBe(1)
})

test('item c: one rule for the next intake in the three reads, month-only intakes at their next occurrence', () => {
  expect(SQL).toContain('create or replace function portal.intake_next_key_v1(p_label text, p_year integer, p_start date, p_today date)')
  expect(SQL).toContain('when mo.m >= extract(month from p_today)::int then make_date(extract(year from p_today)::int, mo.m, 1)')
  for (const fn of ['catalogue.portal_course_cards_v1', 'pipeline.portal_course_snapshot_v1', 'public.portal_saved_list_v1']) expect(SQL).toContain(`'pre-check: ${fn}`)
  expect(SQL.match(/order by portal\.intake_next_key_v1\(i\.intake_label, i\.intake_year, i\.start_date, /g)).toHaveLength(3)
  // the post-check proves IHM 118071E's case on 8 Dec: March 2027 comes before November 2027
  expect(SQL).toContain("portal.intake_next_key_v1('March', null, null, date '2026-12-08') <> date '2027-03-01'")
  expect(SQL).toContain("portal.intake_next_key_v1('November', null, null, date '2026-12-08') <> date '2027-11-01'")
})

test('part 1: a provider name typed without its small words, only when none was read and only names whose every word is typed', () => {
  const add = searchEdits().find(e => e.n.includes('s1800 (FB-11D.C13-01 to C16-01)')).n
  expect(add).toContain("if cardinality(v_prov_ids) = 0 and v_t ~ '\\m(university|college|institute)\\M' then")
  expect(add).toContain("and not exists (select 1 from unnest(string_to_array(z.core, ' ')) w where position(' ' || w || ' ' in v_t) = 0)")
  expect(add).toContain("v_pnw := '\\m((the|of|and|at) )*' || replace(r.core, ' ', ' ((the|of|and|at) )*') || '\\M';")
  expect(SQL).toContain(`'The University Melbourne Master of Commerce'`)
})

test('part 2: "over N" is a minimum annual fee in the same Budget chip; a duration is never read as a fee', () => {
  const all = searchEdits().map(e => e.n).join('\n')
  expect(all).toContain("v_budget_min := replace(m[3], ',', '')::numeric")
  expect(all).toContain("(v_budget_min is null or (f.fee->>'amount')::numeric >= v_budget_min)")
  expect(all).toContain("else 'Over ' || v_cur_sym || to_char(v_budget_min, 'FM999,999,999') end")
  expect(all).toContain("'min_amount', v_budget_min")
  expect(all).toContain("then 'Below the minimum (' else 'Above the budget (' end")
  expect(SQL).toContain("'nursing at least 2 years'")
})
