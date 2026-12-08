// Guards: CF-247 s1806 (COORD-20261208-426 item 10, COORD-20261208-439; Platform Admin "Yes to all" 8 Dec 2026 09:24): a course page is captured in the international view its university's mapping declares (page_view): a cookie view (RFC 6265 token names, UTS) is a direct read only, a fragment (La Trobe), local storage (Sydney) or query (Melbourne) view is one rendered Firecrawl read; local storage is set only by one fixed script from the checked key and value; a page that does not show the declared marker is refused INTERNATIONAL_VIEW_NOT_SHOWN and never stored; the fetch stage applies the view to course pages only; no consumer API change
// CF-247 s1806. supabase/migrations/20261213250200_cf247_s1806_international_view_capture.sql; ondemand-crawl v1.12.0
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { cookieOk, viewUrl, localStorageScript, viewShown } from '../../supabase/functions/ondemand-crawl/page.ts'

const M = fs.readFileSync('supabase/migrations/20261213250200_cf247_s1806_international_view_capture.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const E = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')

test('the declared page_view becomes a checked capture view; the fetch stage applies it to course pages only (guarded edit)', () => {
  expect(M).toMatch(/^-- Replaces: security\.workflow_stage_v1 as live on 8 Dec 2026 \(prosrc md5 7b6448a561ca73f44fe3eaa4d316c684\)/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).toContain('alter table pipeline.ondemand_crawls add column if not exists request_view jsonb;')
  expect(body).toContain("values ('pipeline', 'ondemand.view_wait_ms', 'On demand: wait after rendering an international view',")
  expect(body).toContain("order by case x.state when 'active' then 1 when 'qualified' then 2 else 3 end, x.version desc limit 1;")
  expect(body).toContain("if nm !~ '^[!#$%&''*+.^_`|~0-9A-Za-z-]{1,100}$' or val !~ '^[^;\\s,\"\\\\]{0,200}$' then return null; end if;")
  expect(body).toContain("lsv := replace(lsv, '{year}', yr::text);")
  expect(body).toContain("<> '7b6448a561ca73f44fe3eaa4d316c684' then")
  expect(body).toContain("case when q.kind = 'course' then security.page_view_capture_v1(r.provider_id) end);")
  expect(body).toContain("update pipeline.ondemand_crawls c set request_view = p_view where c.id = (v_res ->> 'crawl_id')::uuid;")
  expect(body).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'")
  expect(body).toContain("raise exception 's1806 read-back: Sydney view is %', v;")
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
})

test('ondemand-crawl v1.12.0: cookie views stay direct, other views are one rendered Firecrawl read, and an unshown view is never stored', () => {
  expect(E).toContain('const VERSION = "ondemand-crawl-v1.12.0";')
  expect(E).toContain('const { data: vw } = await c.rpc("svc_ondemand_crawl_view_v1", { p_crawl: crawl });')
  expect(E).toContain('if (cookie && !cookieOk(cookie)) {')
  expect(E).toContain('} else if (view?.render) {  // s1806: a rendered international view')
  expect(E).toContain('body.actions = [{ type: "executeJavascript", script: localStorageScript(view.ls_key, view.ls_value) }')
  expect(E).toContain('if (view && !cap.error && !viewShown(cap.html, view.marker)) cap = { ...cap, html: "", markdown: "", error: "INTERNATIONAL_VIEW_NOT_SHOWN" };')
  expect(E).toContain('const stop = await robotsGate(url);')
  expect(E.match(/executeJavascript/g)).toHaveLength(1)
})

test('the view helpers: cookie names with "-", the rendered address, the one script (no injection), the marker check', () => {
  expect(cookieOk('student-type=international')).toBe(true)
  expect(cookieOk('a=b; c-d=e')).toBe(true)
  expect(cookieOk('bad name=x')).toBe(false)
  expect(cookieOk('a=b"')).toBe(false)
  expect(viewUrl('https://www.latrobe.edu.au/courses/x', '/overview?studentType=int')).toBe('https://www.latrobe.edu.au/courses/x#/overview?studentType=int')
  expect(viewUrl('https://www.latrobe.edu.au/courses/x#old')).toBe('https://www.latrobe.edu.au/courses/x')
  expect(localStorageScript('page-course-search.personalisation', '{"year": "2027"}'))
    .toBe('localStorage.setItem("page-course-search.personalisation", "{\\"year\\": \\"2027\\"}"); location.reload();')
  expect(localStorageScript('k"); alert(1); ("', 'v')).toBe('localStorage.setItem("k\\"); alert(1); (\\"", "v"); location.reload();')
  expect(viewShown('<p>CRICOS code: 077475F</p>', 'cricos code:')).toBe(true)
  expect(viewShown('<p>Indicative course information for local students</p>', 'Indicative course information for international students')).toBe(false)
  expect(viewShown('<p>any</p>', null)).toBe(true)
})
