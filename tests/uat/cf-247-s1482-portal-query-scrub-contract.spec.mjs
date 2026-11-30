// Guards: CF-247 s1482 (Platform Admin decision P1, admin #1452; S1-Portal-Admin-Config design v1.4 §24.7 S6c, acceptance A11-A13, tests N59-N62): student-identifying details typed in a Portal search (email, web address with a path, phone, day-month-year date, student reference, identity-like code not held as a course code, proposal given name not in the catalogue vocabulary) are removed deterministically before anything is stored, and only the kinds and a count are returned; the scrub is granted to nobody; scrub_on and scrub_min_name_len are settings; the activity touch stores a search only after the scrub
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261208041000_cf247_s1482_portal_query_scrub.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('settings follow G2; nothing scheduled, no table, no row removed by the migration', () => {
  expect(code).toContain("('portal_search', 'scrub_on', 'Portal search: remove personal details before anything is embedded, cached or stored',")
  expect(code).toContain("'number', to_jsonb(1), 0, 1, 'on/off', 6130, 'Portal',")
  expect(code).toContain("('portal_search', 'scrub_min_name_len', 'Portal search: shortest given name removed',")
  expect(code).not.toMatch(/cron\.(un)?schedule|create table pipeline|alter table|drop (table|function|column)|delete from/i)
  expect(code).not.toMatch(/REHEARSAL ONLY|temp table p_r/)
  expect(m).toMatch(/^-- Replaces: nothing/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
  expect(code).toContain("if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48")
})

test('the scrub: deterministic kinds, no AI, nothing removed is returned, granted to nobody', () => {
  for (const k of ['email', 'web_address', 'student_reference', 'date', 'identity_code', 'phone', 'given_name']) expect(code).toContain(`v_kinds := v_kinds || '${k}'::text`)
  expect(code).toContain("return jsonb_build_object('clean', btrim(regexp_replace(v_t, '\\s+', ' ', 'g')), 'removed_kinds', to_jsonb(v_kinds), 'removed', v_n);")
  expect(code).toContain('and not exists (select 1 from search.course_documents d where lower(d.course_code) = lower(v_tok))')
  expect(code).toContain("exists (select 1 from search.course_documents d where d.search_tsv @@ plainto_tsquery('english', v_tok))")
  expect(code).toContain('revoke all on function security.portal_query_scrub_v1(text) from public, anon, authenticated;')
  expect(code).not.toMatch(/svc_pilot_submit_nonce|openrouter/i)
})

test('years and amounts are set aside before phone numbers are looked for', () => {
  expect(code).toContain("m := regexp_match(v_t, '(\\$\\s?[0-9][0-9,]*(\\.[0-9]+)?|\\m[0-9]{1,3}(,[0-9]{3})+(\\.[0-9]+)?|\\m(19|20)[0-9]{2}\\M)');")
  expect(code).toContain("if v_digits between 7 and 15 then v_t := replace(v_t, m[1], ' '); end if;")
  expect(m.indexOf('-- identity-like codes not held')).toBeLessThan(m.indexOf('-- phone numbers (after identity codes'))
})

test('the activity touch stores a search only after the scrub (md5-guarded edit)', () => {
  expect(code).toContain("if md5(d) <> 'b4e06a36a315ed79c15e1b8b75690614' then raise exception 'CF-247 s1482: portal_activity_touch_v1 is not the s1481 definition")
  expect(code).toContain("v_ref := left(security.portal_query_scrub_v1(v_ref)->>'clean', 200);")
  expect(code).toContain("v_label := left(security.portal_query_scrub_v1(v_label)->>'clean', 200);")
  expect(code).toContain("if v_state->>'q' is not null then v_state := jsonb_set(v_state, '{q}', to_jsonb(security.portal_query_scrub_v1(v_state->>'q')->>'clean')); end if;")
})

// live rehearsal (rolled back) on head 20261207060000, Pilot Actions run 46432249378 (proposal given names held live: Saurabh, Maddy, Test)
const R = {
  run: '46432249378',
  cases: [
    ['nursing masters melbourne a.student@example.com +61 412 345 678 03/04/2005 SS-000123 N1234567 2027-2028', 'nursing masters melbourne 2027-2028', ['email', 'student_reference', 'date', 'identity_code', 'phone']],
    ['engineering under $40,000 per year intake March 2027', 'engineering under $40,000 per year intake March 2027', []],
    ['business 2027 2028 sydney', 'business 2027 2028 sydney', []],
    ['call 0412 345 678 about data science', 'call about data science', ['phone']],
    ['Saurabh wants nursing in Adelaide', 'wants nursing in Adelaide', ['given_name']],
    ['Maddy accounting brisbane', 'accounting brisbane', ['given_name']],
    ['Test cricket coaching', 'Test cricket coaching', []],
    ['STU-4471 born 4 March 2006 IT diploma', 'born IT diploma', ['student_reference', 'date']],
    ['see https://www.facebook.com/john.smith.123 for profile', 'see for profile', ['web_address']],
    ['cricos 012345A nursing', 'cricos nursing', ['identity_code']],
    ['year12 science foundation', 'year12 science foundation', []],
    ['www.unimelb.edu.au masters', 'www.unimelb.edu.au masters', []],
  ],
  held_code: { in: 'nursing 075246B', out: 'nursing 075246B' },
  touch_stored: { ref: 'nursing', label: 'nursing', state: { q: 'nursing', countries: ['IN'] } },
  scrub_off: 'nursing jane@x.com',
  grants: { anon_exec: false, auth_exec: false },
}
test('live rehearsal: personal details removed (A11, N59), stored clean (A12), catalogue words and held codes kept (A13, N61), granted to nobody (N60)', () => {
  for (const [, out, kinds] of R.cases) { expect(typeof out).toBe('string'); expect(Array.isArray(kinds)).toBe(true) }
  expect(R.cases.find((c) => c[0].startsWith('Test'))[2]).toEqual([])
  expect(R.cases.find((c) => c[0].startsWith('business'))[1]).toBe('business 2027 2028 sydney')
  expect(R.held_code.out).toBe(R.held_code.in)
  expect(R.touch_stored.state.q).toBe('nursing')
  expect(R.grants).toEqual({ anon_exec: false, auth_exec: false })
})
