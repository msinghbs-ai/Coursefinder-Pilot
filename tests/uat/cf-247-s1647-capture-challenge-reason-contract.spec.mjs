// Guards: CF-247 s1647 (COORD-20261205-165 (3)): a page capture tells a challenge page (its own title, or a platform or captcha marker on a page with almost no text) from an ordinary page that carries a captcha form, never bypasses a challenge, and keeps every refusal's reason on the crawl (svc_ondemand_crawl_reason_v1)
// CF-247 s1647. supabase/functions/ondemand-crawl/page.ts, index.ts v1.2.0, supabase/migrations/20261213096000_cf247_s1647_crawl_refusal_reason.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const pg = await import(pathToFileURL('supabase/functions/ondemand-crawl/page.ts').href)
const F = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
const M = fs.readFileSync('supabase/migrations/20261213096000_cf247_s1647_crawl_refusal_reason.sql', 'utf8')
const body = 'Applicants must meet the English language requirements. '.repeat(60)

test('an ordinary page with a reCAPTCHA form or a bot-detection script is not a challenge', () => {
  expect(pg.challengeMarker(`<html><title>English language requirements | JCU</title><body><p>${body}</p><form><div class="g-recaptcha" data-sitekey="x"></div></form><script src="https://www.google.com/recaptcha/api.js"></script></body></html>`)).toBeNull()
  expect(pg.challengeMarker(`<html><title>Courses</title><body><p>${body}</p><script src="/cdn-cgi/challenge-platform/scripts/jsd/main.js"></script></body></html>`)).toBeNull()
})

test('a challenge page is one: its title, or a marker on a page with almost no text', () => {
  expect(pg.challengeMarker('<html><head><title>Just a moment...</title></head><body>Checking your browser</body></html>')).toBe('title:just a moment')
  expect(pg.challengeMarker('<html><title>Pardon Our Interruption</title><body>' + body + '</body></html>')).toBe('title:pardon our interruption')
  expect(pg.challengeMarker('<html><title>Welcome</title><body><div id="cf-chl-widget"></div><p>One moment</p></body></html>')).toBe('marker:cf-chl-')
  expect(pg.challengeMarker('<html><title>x</title><body>Please complete the captcha to continue.</body></html>')).toBe('marker:captcha')
})

test('the edge names what failed and keeps the reason on the crawl; the migration adds the reason function only', () => {
  expect(F).toMatch(/const VERSION = "ondemand-crawl-v1\.([2-9]|[1-9][0-9])\.[0-9]+";/)  // s1654: v1.3.0 keeps the s1647 behaviour
  expect(F).not.toMatch(/const CHALLENGE = /)
  expect(F).toContain('directError = !r.ok ? `DIRECT_HTTP_${r.status}` : mark ? `DIRECT_CHALLENGE:${mark}` : "DIRECT_NOT_READABLE";')
  expect(F).toContain('const why = !r?.accepted ? `FIRECRAWL_NOT_ACCEPTED_${r?.code ?? "NO_ANSWER"}` : !html ? "FIRECRAWL_EMPTY" : mark ? `FIRECRAWL_CHALLENGE:${mark}` : "";')
  expect(F).toContain('error: (errors.join("; ") || "NO_READ_ROUTE").slice(0, 200)')  // s1819: every route's reason, in the order tried
  expect(F).toContain('await c.rpc("svc_ondemand_crawl_reason_v1", { p_crawl: crawl, p_code: code });')
  expect(M).toMatch(/^-- Replaces: nothing/m); expect(M).toMatch(/^-- Retires: a refusal with no reason on the crawl\./m)
  expect(M).toContain("update pipeline.ondemand_crawls set refused = left(btrim(p_code), 200) where id = p_crawl and refused is null and coalesce(btrim(p_code), '') <> '';")
  expect(M).toContain('grant execute on function public.svc_ondemand_crawl_reason_v1(uuid, text) to service_role;')
  const code = M.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})
