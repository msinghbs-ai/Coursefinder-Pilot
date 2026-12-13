// Guards: CF-247 RULE 0.1 approval "v7.2 close: reader gaps and self-recovery" (Platform Admin, by name, in writing, 10 Dec 2026 07:52 AEDT), item 4: the $0 direct read of an on-demand page capture keeps a page served as JSON (a university's own course data address) or plain text, stored as text, instead of refusing it DIRECT_NOT_READABLE and spending a Firecrawl credit; robots.txt and the challenge check still apply.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const IDX = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')

test('the direct read accepts HTML, JSON and plain text, and nothing else', async () => {
  const { readableType } = await import(pathToFileURL('supabase/functions/ondemand-crawl/page.ts').href)
  for (const t of ['text/html; charset=utf-8', 'application/json', 'application/json; charset=UTF-8', 'application/ld+json', 'text/plain', null, '']) expect(readableType(t), String(t)).toBe(true)
  for (const t of ['application/pdf', 'image/png', 'application/octet-stream', 'text/css']) expect(readableType(t), t).toBe(false)
})

test('both direct reads (with and without a cookie) use it, ask for JSON and text too, and keep the challenge check', () => {
  expect(IDX.match(/readableType\(r\.headers\.get\("content-type"\)\)/g)).toHaveLength(2)
  expect(IDX).not.toContain('/html/i.test(r.headers.get("content-type") || "text/html")')
  expect(IDX).toContain('const ACCEPT = "text/html, application/json;q=0.9, text/plain;q=0.8";')
  expect(IDX.match(/accept: ACCEPT/g)).toHaveLength(2)
  expect(IDX).toContain('const mark = html ? challengeMarker(html) : null;  // s1647')
  expect(IDX).toContain('const stop = await robotsGate(url);  // s1819')
  expect(IDX).toMatch(/const VERSION = "ondemand-crawl-v1\.(1[2-9]|[2-9][0-9])\.[0-9]+";/)  // s1930: v1.13.0 keeps the v1.12.0 direct read
})
