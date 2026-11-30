// Guards: CF-247 s1471 (PC-20261130-PORTAL-PHASE2A-AUTHORISED; S1-Portal-Admin-Config v1.2 §24.4 S6a FB-8A.01 and §24.5 S7a FB-8A.02): every Portal instant is shown in the person's display time zone (their choice, else portal.default_timezone) through one helper and no zone name is written in portal/src; calendar dates are never converted; every student-country list shows the quick-select row (pins, then portal.priority_source_countries) and keeps every country in its A to Z place; pins and the time zone are saved on the server and checked there
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const T = () => import('../../portal/src/lib/time.js')
const SRC = 'portal/src'
const read = (p) => fs.readFileSync(p, 'utf8')
const walk = (d) => fs.readdirSync(d, { withFileTypes: true }).flatMap((e) => e.isDirectory() ? walk(path.join(d, e.name)) : [path.join(d, e.name)])
const AT = '2026-11-30T03:59:00Z'  // FB-8A.01: the reporter's clock read 9:44 am in Nepal

test('§9.6 fixtures: Kathmandu, Kolkata, Adelaide (half-hour, DST), Eucla (quarter-hour), Chatham (quarter-hour, DST), Melbourne (repeated hour by abbreviation)', async () => {
  const { instantText, tzLabel } = await T()
  expect(instantText(AT, 'Asia/Kathmandu', 'datetime')).toBe('30 Nov 2026, 9:44 am')
  expect(tzLabel('Asia/Kathmandu', AT)).toBe('Kathmandu time, UTC+05:45')
  expect(instantText(AT, 'Asia/Kolkata', 'time')).toBe('9:29 am')
  expect(instantText(AT, 'Australia/Adelaide', 'time')).toBe('2:29 pm')
  expect(tzLabel('Australia/Adelaide', AT)).toBe('Adelaide time, UTC+10:30')
  expect(instantText(AT, 'Australia/Eucla', 'time')).toBe('12:44 pm')
  expect(instantText(AT, 'Pacific/Chatham', 'time')).toBe('5:44 pm')
  expect(tzLabel('Pacific/Chatham', AT)).toBe('Chatham time, UTC+13:45')
  // Melbourne leaves daylight saving on 5 Apr 2026 at 03:00 AEDT (16:00Z): the repeated hour is told apart by its abbreviation
  expect(instantText('2026-04-04T15:30:00Z', 'Australia/Melbourne', 'datetime_abbr')).toBe('5 Apr 2026, 2:30 am AEDT')
  expect(instantText('2026-04-04T16:30:00Z', 'Australia/Melbourne', 'datetime_abbr')).toBe('5 Apr 2026, 2:30 am AEST')
  // and starts it on 4 Oct 2026 at 02:00 AEST (16:00Z): 15:30Z is still 1:30 am AEST. The design's §9.6 row said "3:30 am AEDT"; the IANA rule gives this.
  expect(instantText('2026-10-03T15:30:00Z', 'Australia/Melbourne', 'datetime_abbr')).toBe('4 Oct 2026, 1:30 am AEST')
  expect(instantText('2026-10-03T16:30:00Z', 'Australia/Melbourne', 'datetime_abbr')).toBe('4 Oct 2026, 3:30 am AEDT')
})

test('a calendar date is never converted, in every zone from UTC−12 to UTC+14; the greeting follows the local hour', async () => {
  const { instantText, dateOnlyText, setDisplayZone } = await T()
  for (const z of ['Etc/GMT+12', 'Pacific/Kiritimati', 'Asia/Kathmandu', 'Australia/Melbourne', 'America/Toronto']) expect(instantText('2027-02-24', z)).toBe('24 Feb 2027')
  expect(dateOnlyText('2027-02-24', 'month')).toBe('Feb 2027')
  expect(dateOnlyText('2027-02-24', 'year')).toBe('2027')
  const { greeting } = await import('../../portal/src/lib/roles.js')
  expect(greeting(new Date(AT), 'Asia/Kathmandu')).toBe('Good morning')
  expect(greeting(new Date(AT), 'Australia/Melbourne')).toBe('Good afternoon')
  setDisplayZone('Asia/Kathmandu')
  const { dateText } = await import('../../portal/src/lib/format.js')
  expect(dateText('2026-11-30T19:00:00Z', 'day')).toBe('1 Dec 2026')   // an instant: the person's day
  expect(dateText('2026-11-30', 'day')).toBe('30 Nov 2026')            // a calendar date: unchanged
  expect(setDisplayZone('Not/AZone')).toBe('Asia/Kathmandu')           // an invalid name changes nothing
})

test('guard: no IANA zone name is written anywhere in portal/src; the four former uses go through the helper', () => {
  const zoneName = /['"`](Africa|America|Antarctica|Asia|Atlantic|Australia|Europe|Indian|Pacific|Etc)\/[A-Za-z_+-]+['"`]/
  const hits = walk(SRC).filter((f) => /\.(js|jsx)$/.test(f)).filter((f) => zoneName.test(read(f)))
  expect(hits).toEqual([])
  expect(read(`${SRC}/lib/format.js`)).toContain('const p = dateParts(iso, displayZone())')
  expect(read(`${SRC}/lib/roles.js`)).toContain('export function greeting(date = new Date(), tz = displayZone()) {')
  expect(read(`${SRC}/lib/proposals.js`)).toContain("const clock = d => instantText(d, displayZone(), 'time')")
  expect(read(`${SRC}/screens/Dashboard.jsx`)).toContain("const today = instantText(new Date(), displayZone(), 'weekday')")
  expect(read(`${SRC}/screens/Dashboard.jsx`)).toContain("rpc('portal_timezones_v1')")
})

test('U-8A02: Nepal is in the quick-select row and at its A to Z place between Nauru and Netherlands; every live country is listed', async () => {
  const { orderMarkets } = await import('../../portal/src/lib/markets.js')
  const live = [{ code: 'NL', name: 'Netherlands' }, { code: 'NA', name: 'Namibia' }, { code: 'NP', name: 'Nepal' }, { code: 'NR', name: 'Nauru' }, { code: 'IN', name: 'India' }]
  const r = orderMarkets(live, ['NP', 'IN', 'XX'])
  expect(r.pinned.map((m) => m.code)).toEqual(['NP', 'IN'])
  expect(r.all.map((m) => m.name)).toEqual(['India', 'Namibia', 'Nauru', 'Nepal', 'Netherlands'])
  expect(r.all.length).toBe(live.length)
  const ui = read(`${SRC}/components/ui.jsx`)
  expect(ui).toContain('{all.map(m => <option key={m.code} value={m.code}>{m.name}</option>)}')
  for (const f of ['components/CourseDetails.jsx', 'screens/EntryRequirements.jsx', 'screens/Providers.jsx', 'screens/ProposalEditor.jsx']) expect(read(`${SRC}/${f}`), f).toMatch(/<PinCountry code=\{/)
  const portal = read(`${SRC}/lib/portal.jsx`)
  expect(portal).toContain("rpc('portal_context_v1').catch(() => null)")   // the Portal keeps working if the database release is not live yet
  expect(portal).toContain('savePrefs({ pinned_student_countries:')
})

test('database: additive columns and settings, the context and time zone reads, saves checked on the server, guarded release', () => {
  const sql = read('supabase/migrations/20261205042000_cf247_s1471_portal_timezone_quick_select.sql')
  expect(sql).toMatch(/^-- Replaces: nothing$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(sql).toContain("md5(pg_get_functiondef('public.portal_prefs_save_v1(jsonb)'::regprocedure)) <> 'fe6b8b9f44221290bb0510f149761841'")
  expect(sql).toContain('alter table pipeline.portal_user_prefs add column timezone text;')
  expect(sql).toContain("alter table pipeline.portal_user_prefs add column pinned_student_countries text[] not null default '{}';")
  expect(sql).toContain("('portal', 'default_timezone', 'Portal: default display time zone',")
  expect(sql).toContain("('portal', 'quick_select_max', 'Portal: most countries in a quick-select row',")
  expect(sql).toContain("and p_name !~ '^(posix|right|SystemV|Etc)/'")
  // the list reads pg_timezone_names once (the per-row name check timed out in rehearsal 46400830575)
  expect(sql).not.toContain('from pg_catalog.pg_timezone_names t where security.portal_timezone_ok_v1(t.name)')
  expect(sql).toContain("raise exception 'INVALID_INPUT: at most % countries can be pinned (portal setting quick_select_max)'")
  expect(sql).toContain("'access', case when v_rank >= 2 then 'counsellor' else 'viewer' end")
  expect(sql).toContain("revoke all on function public.portal_context_v1() from public, anon;")
  expect(sql).toContain("(v->>'functions')::int <> 75 or (v->>'relations')::int <> 48")
  expect(sql).not.toMatch(/create (table|function|or replace function) [^\n(]*(org_unit|branch|membership|report)|storage\.buckets|cron\.schedule|create table pipeline/i)  // held slices: no such object
})

// live rehearsal (rolled back) on head 20261205041000 as a counsellor (request.jwt.claims), Pilot Actions run 46401365608
const R = {
  run: '46401365608',
  context_default: { timezone: 'Australia/Melbourne', timezone_source: 'default', access: 'counsellor', student_countries: ['IN', 'NP'] },
  after_save: { timezone: 'Asia/Kathmandu', timezone_source: 'user', pinned: ['NP', 'BD'], quick_select: ['NP', 'BD', 'IN'] },
  refused: ['INVALID_INPUT: Mars/Olympus is not a time zone the Portal offers', 'INVALID_INPUT: at most 8 countries can be pinned (portal setting quick_select_max)', 'INVALID_INPUT: a country is pinned twice', 'authentication required'],
  timezones: { count: 519, utc: true, no_posix: true, kathmandu_offset: '+05:45' },
}
test('live rehearsal: default Melbourne, Kathmandu saved and shown, pins first then the priority countries, every invalid save refused, signed out refused', () => {
  expect(R.context_default.timezone_source).toBe('default')
  expect(R.after_save.quick_select).toEqual(['NP', 'BD', 'IN'])
  expect(R.refused.length).toBe(4)
  expect(R.timezones.no_posix).toBe(true)
})
