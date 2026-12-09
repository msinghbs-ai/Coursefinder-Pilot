// Guards: CF-247 s1614 (Platform Admin 4 Dec 2026 19:40 queue (3); COORD-20261204-080 (5a)): a one-page capture keeps the query string, stays on the provider's own site, reserves first and settles at credits used, reads directly before Firecrawl, stores only the requested address in English, and records it only at that address; D41: an address with a language query parameter or a language path segment is refused before anything is reserved or fetched (COORD-20261204-087, 088)
// CF-247 s1614. supabase/migrations/20261213075000_cf247_s1614_ondemand_page_capture.sql, supabase/functions/ondemand-crawl/index.ts and page.ts
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213075000_cf247_s1614_ondemand_page_capture.sql', 'utf8')
const F = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')

async function bundle(src, name) {
  const out = path.join(os.tmpdir(), `${name}-${process.pid}.mjs`)
  execFileSync('npx', ['esbuild', src, '--bundle', '--format=esm', '--platform=node', `--outfile=${out}`, '--log-level=error'])
  return import(out)
}

test('the live page writer is checked first; two exact replacements, each found once; the capture function is new', () => {
  expect(M).toContain("<> '298aec6244f0bfeaa31e83274cffec01' then")
  expect(M).toContain("to_regprocedure('security.ondemand_page_capture_v1(uuid,text,text,text,text)') is not null")
  expect(M.match(/was not found once'; end if;/g)).toHaveLength(2)
})

test('only the fragment is dropped: the query string is part of the address and kept to the 1,000-character limit', () => {
  expect(M).toContain("v_url := regexp_replace(btrim(coalesce(p_url, '')), '#.*$', '');")
  expect(M).toContain("v_url := 'https://' || v_host || coalesce(substring(v_url from '^https://[^/?#]+([/?].*)$'), '/');")
  expect(M).toContain("if length(v_url) > 1000 then raise exception")
  // the same normalisation, run here on UWA's list address
  const u = 'https://WWW.Fees.uwa.edu.au/Browse/BrowseCourses?year=2027&type=I#top'.replace(/#.*$/, '')
  const host = u.match(/^https:\/\/([^/?#]+)/)[1].toLowerCase()
  expect('https://' + host + (u.match(/^https:\/\/[^/?#]+([/?].*)$/) || [, '/'])[1]).toBe('https://www.fees.uwa.edu.au/Browse/BrowseCourses?year=2027&type=I')
})

test('the address is on the provider\'s own site or a subdomain; the switch, a reason and one capture of an address at a time', () => {
  expect(M).toContain("if not (v_host = v_site or v_host like '%.' || v_site) then")
  expect(M).toContain("when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'")
  expect(M).toContain("c.page_url = v_url and c.state in ('starting', 'running')) then 'a capture of this address is in progress'")
  expect(M).toContain("raise exception 'INVALID_INPUT: a reason is required'")
  expect(M).toContain("if coalesce(p_read, '') not in ('direct_first', 'firecrawl') then")
})

test('the worst case is reserved before dispatch (page limit 1); a refused reservation dispatches nothing', () => {
  expect(M).toContain("v_limit := greatest(ceil(security.pipeline_num_v1('ondemand.scrape_worst_credits', 5))::int, 1);")
  const reserve = M.indexOf("security.spend_reserve_v1('ondemand-crawl:' || v_id::text, v_limit, 'ondemand_crawl', p_provider, v_url")
  const dispatch = M.indexOf("perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'page'")
  expect(reserve).toBeGreaterThan(0)
  expect(dispatch).toBeGreaterThan(reserve)
  expect(M).toContain("if v_why is not null then return jsonb_build_object('crawl_id', v_id, 'state', 'refused'")
  expect(M).toContain("'{}'::text[], 1, v_url, p_read,")
  expect(M).toContain('from public, anon, authenticated;  -- as the two crawl starts: postgres only')
})

test('D41: a language query parameter or a language path segment is refused before anything is reserved or fetched', () => {
  const lang = M.indexOf("if v_query ~* '(^|&)(language|lang|hl|locale)=' then")
  const reserve = M.indexOf('security.spend_reserve_v1(')
  expect(lang).toBeGreaterThan(0)
  expect(reserve).toBeGreaterThan(lang)
  expect(M).toContain("v_why := coalesce(v_why, case when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'")
  expect(M).toContain("and exists (select 1 from ref.languages l where l.code = split_part(replace(s.seg, '_', '-'), '-', 1) and l.status = 'active')")
  expect(M).toContain('on conflict (code) do nothing;')
  // the table is made before the seed, as live: RLS on, service_role only (COORD-20261204-092 (4), 097)
  const ddl = M.indexOf("create table if not exists ref.languages (code text primary key, name text not null, status text not null default 'active');")
  expect(ddl).toBeGreaterThan(0)
  expect(M.indexOf('insert into ref.languages (code, name) values')).toBeGreaterThan(ddl)
  expect(M).toContain('alter table ref.languages enable row level security;')
  expect(M).toContain('revoke all on table ref.languages from public, anon, authenticated;')
  expect(M).toContain('grant all on table ref.languages to service_role;')
  // the same rules, run here: Bond's ?language= copies and locale prefixes are refused; UWA's list and English pages are not
  const codes = new Set([...M.matchAll(/^ {2}\('([a-z]{2,3})', '/gm)].map((m) => m[1]))
  expect(codes.size).toBe(191)
  const refused = (url) => {
    const q = (url.match(/\?(.*)$/) || [, ''])[1], p = (url.match(/^https:\/\/[^/?#]+(\/[^?#]*)/) || [, '/'])[1].toLowerCase()
    if (/(^|&)(language|lang|hl|locale)=/i.test(q)) return true
    return p.replace(/^\/+|\/+$/g, '').split('/').some((seg, i) => /^[a-z]{2,3}([-_]([a-z]{2}|hans|hant|latn|cyrl|arab|[0-9]{3}))?$/.test(seg)
      && (i === 0 || /[-_]/.test(seg)) && seg.replace('_', '-').split('-')[0] !== 'en' && codes.has(seg.replace('_', '-').split('-')[0]))
  }
  expect(refused('https://bond.edu.au/program/master-of-finance?language=zh-CN')).toBe(true)
  expect(refused('https://www.example.edu.au/page?a=1&hl=vi')).toBe(true)
  expect(refused('https://www.example.edu.au/zh/study')).toBe(true)
  expect(refused('https://www.example.edu.au/study/zh-cn/fees')).toBe(true)
  expect(refused('https://www.fees.uwa.edu.au/Browse/BrowseCourses?year=2027&type=I')).toBe(false)
  expect(refused('https://www.example.edu.au/en/study/fees')).toBe(false)
  expect(refused('https://www.example.edu.au/study/it/bachelor')).toBe(false)
  expect(refused('https://www.example.edu.au/au/international')).toBe(false)
})

test('the page writer records a capture only at its requested address and labels how it was read', () => {
  expect(M).toContain("if r.page_url is not null and p_url is distinct from r.page_url then return jsonb_build_object('ok', false, 'code', 'NOT_THE_REQUESTED_ADDRESS'); end if;")
  expect(M).toContain("'read_via', case when r.page_url is null then 'firecrawl_crawl' when p_job like '%:direct' then 'direct_read' else 'firecrawl_scrape' end")
})

test('edge: robots.txt, then the direct read, then one Firecrawl scrape through the shared client, in English', () => {
  expect(F).toMatch(/const VERSION = "ondemand-crawl-v1\.\d+\.\d+";/)  // s1647 moved it to v1.2.0 (challenge markers, refusal reasons); the s1614 order of reads stays
  expect(F).toContain('if (b.action === "page") { const out = await capturePage(c, b);')
  const robots = F.indexOf('if (!robotsAllows(robots, u.pathname + u.search)) return')
  const direct = F.indexOf('const r = await fetch(u, { redirect: "follow", headers: { "user-agent": UA, "accept-language": "en-AU,en;q=0.9"')
  // v7.2 close item 8: the same scrape may also carry the mapping's declared steps (", ...(actions ? { actions } : {}) }")
  const scrape = F.indexOf('await fcx.scrape({ url, formats: ["rawHtml", "markdown"], onlyMainContent: false, location: { country: "AU", languages: ["en-AU"] }')
  expect(robots).toBeGreaterThan(0)
  expect(direct).toBeGreaterThan(robots)
  expect(scrape).toBeGreaterThan(direct)
  expect(F).toContain('{ use_case: "ondemand_page_capture", provider_id: provider, url, fresh: true }')
})

test('edge: a redirect or another language is not stored; stored before recorded (C31); every exit settles the reservation', () => {
  expect(F).toContain('if (!sameAddress(cap.finalUrl, url)) {')  // s1675 (ENG-012): a redirect off the provider's hosts is refused with its target; one on them is followed
  expect(F).toContain('if (!ownHost(target, hosts)) return await fail(`REDIRECTED: ${target}`.slice(0, 200));')  // s1678: the host test is shared with the cookie read
  expect(F).toContain('if (!pageIsEnglish(cap.html)) return await fail("NOT_ENGLISH");  // D41')
  const stored = F.indexOf('if (up.error || upMd.error) return await fail("STORAGE_REFUSED");')
  const recorded = F.indexOf('c.rpc("svc_ondemand_crawl_page_v1", { p_job: job, p_url: url,')
  expect(stored).toBeGreaterThan(0)
  expect(recorded).toBeGreaterThan(stored)
  expect(F).toContain('await c.rpc("svc_ondemand_crawl_started_v1", { p_crawl: crawl, p_job: null, p_error: cap.error });')
  expect(F).toContain('p_job: job, p_ok: false, p_credits: cap.credits, p_refused: 1')
  expect(F).toContain('p_job: job, p_ok: true, p_credits: cap.credits, p_refused: 0')
  expect(F).toContain('catch { return await fail("STORE_FAILED") }')
})

test('the address check keeps the query string exactly; the language check reads <html lang>', async () => {
  const { sameAddress, pageIsEnglish } = await bundle('supabase/functions/ondemand-crawl/page.ts', 's1614-page')
  const A = 'https://www.fees.uwa.edu.au/Browse/BrowseCourses?year=2027&type=I'
  expect(sameAddress(A, A)).toBe(true)
  expect(sameAddress(A, 'https://WWW.fees.uwa.edu.au/Browse/BrowseCourses/?year=2027&type=I')).toBe(true)
  expect(sameAddress(A, 'https://www.fees.uwa.edu.au/Browse/BrowseCourses')).toBe(false)
  expect(sameAddress(A, 'https://www.fees.uwa.edu.au/Browse/BrowseCourses?type=I&year=2027')).toBe(false)
  expect(sameAddress(A, 'https://www.fees.uwa.edu.au/Login?returnUrl=x')).toBe(false)
  expect(sameAddress(A, 'http://www.fees.uwa.edu.au/Browse/BrowseCourses?year=2027&type=I')).toBe(false)
  expect(pageIsEnglish('<html lang="en-AU"><body>x</body></html>')).toBe(true)
  expect(pageIsEnglish('<html><body>x</body></html>')).toBe(true)
  expect(pageIsEnglish('<HTML class="x" lang="zh-CN">')).toBe(false)
})
