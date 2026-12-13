// Guards: CF-247 s1819 (COORD-20261208-440; Platform Admin 8 Dec 2026 10:52, "use firecrawl as first choice; leave this a configurable order in the UI"): every capture reads in one order, the reader rule all.read_order (default firecrawl, stored_capture, direct; per provider; on Settings › Toolsets & limits › Reader rules); robots.txt first, a disallowed path or a challenge stops every route, an unreadable one stops none; fee schedule reads run Firecrawl wherever fees.schedule_routes puts it, through the one client and the spend gate, a challenge never accepted
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213250000_cf247_s1819_read_order.sql', 'utf8')
const E = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
const W = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')

test('the rule: all.read_order, Firecrawl first, on Settings, per provider; nothing dropped, nothing on the consumer API', () => {
  expect(M).toContain(`('all', 'read_order', 'Read order for every capture',`)
  expect(M).toContain(`'enum_list', '["firecrawl", "stored_capture", "direct"]'::jsonb, 1, 'routes'`)
  expect(M).toContain(`select 'global', null, 'all', 'read_order', '["firecrawl", "stored_capture", "direct"]'::jsonb`)
  expect(M).toContain(`select 'reader_rules', k.field || '.' || k.rule_key`)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\s/im)
  expect(M).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
})

test('ondemand-crawl: robots.txt first, then the routes in the order; an explicit firecrawl read and a cookie capture keep their path', () => {
  expect(E).toMatch(/const VERSION = "ondemand-crawl-v1\.(1[1-9]|[2-9][0-9])\.[0-9]+";/)
  expect(E).toContain('p_field: "all", p_key: "read_order" });')
  expect(E).toContain('if (read === "firecrawl") return ["firecrawl"];')
  expect(E).toContain('return order.length ? order : ["firecrawl", "direct"];')
  expect(E).toContain('if (robots && challengeMarker(robots)) return "ROBOTS_CHALLENGE";')
  expect(E).toContain('if (!robotsAllows(robots, u.pathname + u.search)) return "ROBOTS_DISALLOWED";')
  const page = E.slice(E.indexOf('async function readPage('), E.indexOf('// s1802: the format profiles'))
  expect(page.indexOf('if (cookie) return await readWithCookie(url, cookie, hosts);')).toBeLessThan(page.indexOf('await robotsGate(url)'))
  // v7.2 close item 8: a capture with declared steps reads only through Firecrawl; otherwise the read order, after robots.txt as before
  expect(page.indexOf('await robotsGate(url)')).toBeLessThan(page.indexOf('for (const route of actions ? ["firecrawl"] : await readOrder(c, provider, read)) {'))
  const orig = E.slice(E.indexOf('async function readOriginal('), E.indexOf('async function capturePage('))
  expect(orig.indexOf('await robotsGate(url)')).toBeLessThan(orig.indexOf('for (const route of await readOrder(c, provider, "original_file")) {'))
  expect(orig).toContain('if (mark) { errors.push(`FIRECRAWL_CHALLENGE:${mark}`); continue }  // never bypassed')
})

test('fee-schedule-etl: Firecrawl wherever the order puts it, through the one client and the spend gate, proxy basic, a PDF as rawBase64, a challenge never accepted', () => {
  expect(W).toContain('import { fcClient } from "../coverage-sweep/firecrawl.ts";')
  expect(W).not.toContain('if (!(rr && sc.format === "html" && refusedStatus(rr.status))) continue;')
  const fc = W.slice(W.indexOf('} else if (route === "firecrawl") {'), W.indexOf('if (!got) throw Error('))
  expect(fc.indexOf('rpc("svc_fc_spend"')).toBeGreaterThan(0)
  expect(fc.indexOf('rpc("svc_fc_spend"')).toBeLessThan(fc.indexOf('fcx.scrape('))
  expect(fc).toContain('log: async (p) => { await c.rpc("svc_fc_call_log", { p }) }')
  expect(fc).toContain('proxy: "basic"')
  expect(W).not.toMatch(/proxy: "(stealth|enhanced|auto)"/)
  expect(fc).toMatch(/Pardon Our Interruption\|Just a moment/)
  expect(fc).toContain('formats: ["rawBase64"], parsers: []')
  expect(W).toContain('const refusedStatus = (s?: number) => !!s && [401, 403, 406, 429].includes(s);')
})
