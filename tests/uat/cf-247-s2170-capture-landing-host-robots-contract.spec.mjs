// Guards: CF-247 s2170 (COORD-S1 release 160 P0, with release 163 §5 and release 161 §2): a page capture that ends on another host is checked against that host's robots.txt for the final address before anything is stored (refused ROBOTS_DISALLOWED, redirected_to recorded, nothing stored), and the evidence refresh and fee work repair never choose a stored copy closed under release 105 B2 and B5 (valid_to set)
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'
import { test, expect } from '@playwright/test'

const IDX = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
const MIG = fs.readFileSync('supabase/migrations/20261217201800_cf247_s2170_closed_copies_never_chosen.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2170_closed_copies_never_chosen.sql', 'utf8')
const { landingHostRefusal } = await import(pathToFileURL('supabase/functions/ondemand-crawl/page.ts').href)
const { robotsAllows } = await import(pathToFileURL('supabase/functions/coverage-sweep/extract.ts').href)

// fixture robots files, keyed by origin; no real host is named
const ROBOTS = {
  'https://www.example.test': 'User-agent: *\nDisallow: /private/\n',
  'https://open.example.test': 'User-agent: *\nAllow: /\n',
  'https://closed.example.test': 'User-agent: *\nDisallow: /program/\n',
  'https://gate.example.test': '<html><head><title>Just a moment...</title></head><body>cf-chl-</body></html>',
}
const fixtureReader = () => {
  const asked = []
  return { asked, read: async (origin) => { asked.push(origin); if (!(origin in ROBOTS)) throw new Error('unreachable'); return ROBOTS[origin] } }
}

test('same-host redirect: nothing more is read and the capture goes on to store', async () => {
  const f = fixtureReader()
  expect(await landingHostRefusal('https://www.example.test/degrees/a', 'https://www.example.test/degrees/a-2027', f.read, robotsAllows)).toBe('')
  expect(await landingHostRefusal('https://WWW.example.test/x', 'https://www.example.test/y?z=1', f.read, robotsAllows)).toBe('')
  expect(f.asked).toEqual([])
})

test('cross-host redirect to a host whose robots allows the final address: stores', async () => {
  const f = fixtureReader()
  expect(await landingHostRefusal('https://www.example.test/degrees/a', 'https://open.example.test/program/2027/a1', f.read, robotsAllows)).toBe('')
  expect(f.asked).toEqual(['https://open.example.test'])
  // a host whose robots disallows other paths only
  expect(await landingHostRefusal('https://open.example.test/x', 'https://closed.example.test/about', f.read, robotsAllows)).toBe('')
})

test('cross-host redirect to a host whose robots disallows the final address: refused ROBOTS_DISALLOWED', async () => {
  const f = fixtureReader()
  expect(await landingHostRefusal('https://www.example.test/degrees/a', 'https://closed.example.test/program/2027/a1', f.read, robotsAllows)).toBe('ROBOTS_DISALLOWED')
  expect(f.asked).toEqual(['https://closed.example.test'])
})

test('a challenge in place of the landing host robots is refused; an unreadable robots stops nothing (as s1819)', async () => {
  const f = fixtureReader()
  expect(await landingHostRefusal('https://www.example.test/a', 'https://gate.example.test/a', f.read, robotsAllows)).toBe('ROBOTS_CHALLENGE')
  expect(await landingHostRefusal('https://www.example.test/a', 'https://unreachable.example.test/a', f.read, robotsAllows)).toBe('')
  expect(await landingHostRefusal('not a url', 'https://closed.example.test/program/x', f.read, robotsAllows)).toBe('')
})

test('the capture route checks the landing host after recording redirected_to and before the English check and storePage', () => {
  const i = IDX.indexOf('if (!sameAddress(cap.finalUrl, url)) {')
  expect(i).toBeGreaterThan(-1)
  const block = IDX.slice(i, IDX.indexOf('\n  }\n', i))
  const rec = block.indexOf('svc_ondemand_crawl_redirect_v1')
  const chk = block.indexOf('const landing = await landingHostRefusal(url, target, robotsText, robotsAllows);')
  const refuse = block.indexOf('if (landing) return await fail(landing);')
  const eng = block.indexOf('if (!pageIsEnglish(cap.html)) return await fail("NOT_ENGLISH");')
  const store = block.indexOf('storePage(')
  expect(rec).toBeGreaterThan(-1)
  expect(chk).toBeGreaterThan(rec)
  expect(refuse).toBeGreaterThan(chk)
  expect(eng).toBeGreaterThan(refuse)
  expect(store).toBeGreaterThan(eng)
  // one robots reader for the requested host and the landing host
  expect(IDX).toContain('const robots = await robotsText(u.origin);')
  expect(IDX).toMatch(/const VERSION = "ondemand-crawl-v1\.(1[4-9]|[2-9][0-9])\.[0-9]+";/)
  // no host, university or path in the check
  expect(fs.readFileSync('supabase/functions/ondemand-crawl/page.ts', 'utf8')).not.toMatch(/\.edu\.au|handbook|newcastle/i)
})

test('the evidence refresh and the fee work repair never choose a closed copy (release 163 §5)', () => {
  expect(MIG).toContain("md5(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) <> '93571be45e60574c300090584ade60b3'")
  expect(MIG).toContain("md5(pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure)) <> '044db540253769667352764b21299244'")
  expect(MIG).toContain("case when retained.valid_to is not null then 'EVIDENCE_CLOSED' end,")
  expect(MIG).toContain("case when v_paired.valid_to is not null then 'EVIDENCE_CLOSED' end);")
  expect(MIG).toContain('and e.valid_to is null  -- CF-247 s2170')
  expect(MIG).toMatch(/do \$rb\$[\s\S]*EVIDENCE_CLOSED[\s\S]*end \$rb\$;/)
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(MIG).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  // the rolled-back test covers both routes, a closed and an open copy, and ends with the marker
  for (const k of ['EVIDENCE_CLOSED', 'fee_work_repair_v1', 'evidence_refresh_v1', 'valid_to', "raise exception 'CF-DBTEST-PASSED s2170_closed_copies_never_chosen"]) expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/create\s+temp/i)
})
