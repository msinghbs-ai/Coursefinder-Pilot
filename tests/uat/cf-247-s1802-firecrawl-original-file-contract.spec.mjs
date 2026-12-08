// Guards: CF-247 s1802 (COORD-20261208-425, engine decision 16; Platform Admin 8 Dec 2026 07:39 "Firecrawl must fetch the university's document straight to storage"): a format profile may ask Firecrawl for the original file (rawBase64, alone, parsers []); a capture with read original_file reads directly first and asks Firecrawl only when that fails, never accepting a challenge page; the decoded bytes are stored as the evidence (a PDF as application/pdf, hash of the original bytes) and the usual reads are queued
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'
import { expect, test } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213242000_cf247_s1802_firecrawl_original_file.sql', 'utf8')
const F = fs.readFileSync('supabase/functions/coverage-sweep/firecrawl.ts', 'utf8')
const E = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
async function loadFirecrawl() {
  const out = path.join(os.tmpdir(), `fc-s1802-${process.pid}.mjs`)
  execFileSync('node_modules/.bin/esbuild', ['supabase/functions/coverage-sweep/firecrawl.ts', '--bundle', '--format=esm', '--platform=node', `--outfile=${out}`, '--log-level=error'])
  return await import(out)
}

test('the worker check and the client: rawBase64 alone, parsers only [], and a lane request reduced to the original file alone', async () => {
  const { checkProfile, applyProfile, FC_FORMATS } = await loadFirecrawl()
  expect(FC_FORMATS).toContain('rawBase64')
  expect(checkProfile({ formats: ['rawBase64'], parsers: [] }, 'original_file')).toEqual([])
  expect(checkProfile({ formats: ['rawBase64', 'markdown'] }, 'p').join(' ')).toContain('rawBase64 (the original file) is asked for alone')
  expect(checkProfile({ formats: ['rawBase64'], parsers: ['pdf'] }, 'p').join(' ')).toContain('parsers is only []')
  expect(applyProfile({ url: 'u', formats: ['rawBase64', 'markdown'], parsers: ['pdf'] }, null, false)).toEqual({ url: 'u', formats: ['rawBase64'], parsers: [] })
  expect(applyProfile({ url: 'u', formats: ['rawHtml'] }, { formats: ['rawBase64'], parsers: [] }, true)).toMatchObject({ formats: ['rawBase64'], parsers: [], maxAge: 0 })
  expect(F).toContain('raw_base64: accepted ? b64 : "", content_type: String(d?.data?.metadata?.contentType || ""),')
  // the page results every lane reads stay as they were (links, html, markdown)
  expect(F).toContain('html: accepted ? raw : "", markdown: accepted ? md : "", links: accepted && Array.isArray(d?.data?.links) ? (d.data.links as unknown[]).map(String) : [] as string[],')
})

test('the capture: in the read order (s1819), Firecrawl rawBase64 or the direct read, a policy refusal final, a challenge never accepted, a PDF stored as itself', () => {
  expect(E).toMatch(/const VERSION = "ondemand-crawl-v1\.(1[0-9]|[2-9][0-9])\.[0-9]+";/)  // v1.10.1 (COORD-20261208-437) keeps the s1802 capture
  const fn = E.slice(E.indexOf('async function readOriginal('), E.indexOf('async function capturePage('))
  expect(fn.indexOf('readProviderDocument(url, hosts, maxBytes')).toBeGreaterThan(-1)
  expect(fn).toContain('for (const route of await readOrder(c, provider, "original_file")) {')  // s1819: the order is the reader rule all.read_order
  // v1.10.1 (COORD-20261208-437): robots.txt the platform cannot fetch falls through to Firecrawl; disallowed or a challenge stays final
  const final = fn.match(/if \((\/\^\(ROBOTS_[^\n]*?\/)\.test\(directError\)\)/)
  expect(final?.[1]).toBe('/^(ROBOTS_(DISALLOWED|CHALLENGE)|OFF_HOST_REDIRECT|NOT_ENGLISH|DOCUMENT_SIZE)/')
  const re = new RegExp(final[1].slice(1, -1))
  for (const why of ['ROBOTS_DISALLOWED', 'ROBOTS_CHALLENGE', 'OFF_HOST_REDIRECT', 'NOT_ENGLISH', 'DOCUMENT_SIZE']) expect(re.test(why)).toBe(true)
  for (const why of ['ROBOTS_UNAVAILABLE', 'DIRECT_HTTP_403', 'DIRECT_CHALLENGE']) expect(re.test(why)).toBe(false)
  expect(fn).toContain('formats: ["rawBase64"], parsers: []')
  expect(fn).toContain('use_case: "ondemand_original_file"')
  expect(fn).toContain('if (isPdf(bytes)) return { html: "", pdf: bytes,')
  expect(fn).toContain('if (mark) { errors.push(`FIRECRAWL_CHALLENGE:${mark}`); continue }  // never bypassed')  // s1819: the next route is tried; a challenge is never accepted
  expect(fn).toContain('if (bytes.length > maxBytes) return fail("DOCUMENT_SIZE");')
  expect(E).toContain('if (read === "original_file") {  // s1802')
})

test('the database: the server check matches, a capture may ask for original_file, a stored PDF is application/pdf and gets its reads', () => {
  for (const s of ["'screenshot', 'rawBase64'];", "'crawl', 'parsers'];", "rawBase64 (the original file) is asked for alone", "parsers is only [] (a PDF returned as the file, not parsed)",
    "read is direct_first, firecrawl or original_file", "'document_max_bytes', security.pipeline_num_v1('entry.pdf_max_bytes', 0)::int",
    "or r.page_format = 'original_file')", "array['pdf_tables', 'page_text_v1']", "'reads_not_queued'"]) expect(M).toContain(s)
  expect(M).toContain("alter table pipeline.ondemand_crawls add column if not exists page_format text check (page_format is null or page_format = 'original_file');")
  expect(M).toContain('comment on column pipeline.ondemand_crawls.page_format is')
  expect(M).not.toMatch(/drop constraint|^\s*(drop|delete|truncate)\s/im)
  expect(M).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1/)
  expect(fs.readFileSync('tests/fixtures/s1802/s1802-tests.sql', 'utf8')).toContain("'an original file stored as a PDF is evidence of mime application/pdf'")
})
