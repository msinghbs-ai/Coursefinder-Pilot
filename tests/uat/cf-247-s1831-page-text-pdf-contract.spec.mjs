// Guards: CF-247 s1831 (COORD-20261208-446; SPRINT-CAL): page-text-v1 reads a stored PDF (an original_file capture) as its text, page by page, never as its bytes, with the same text preparation and limits; the reader container's smoke test sends a PDF and checks its text comes back
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'

const S = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
const W = fs.readFileSync('.github/workflows/cloudflare-reader-preflight.yml', 'utf8')

test('the container reads a PDF capture as text in /page-text-v1, after the hash check', () => {
  const route = S.slice(S.indexOf('url.pathname === "/page-text-v1"'), S.indexOf('url.pathname === "/entry-tables-v1"'))
  expect(route.indexOf('SOURCE_HASH_MISMATCH')).toBeLessThan(route.indexOf('if (raw[0] === 0x25 && raw[1] === 0x50 && raw[2] === 0x44 && raw[3] === 0x46) {'))
  expect(route).toContain('for (let i = 1; i <= read; i++) pages.push(pdfPageText((await (await doc.getPage(i)).getTextContent()).items));')
  expect(route).toContain('...withClosing(readPageText(pages.join("\\n"), j.url || null, j.opts || {}), j.closing_rows), format: "pdf", pdf_pages: doc.numPages, pdf_pages_read: read })')
  expect(S).toContain('function pdfPageText(items: any[]): string {')
})

test('the smoke test sends a generated PDF and requires its text back', () => {
  expect(W).toContain('python3 scripts/ci/reader-tiny-pdf.py "$RUNNER_TEMP/pt.json"')
  expect(W).toContain(`*'200 pdf "Session 1 commences 1 March 2027'*)`)
  const dir = fs.mkdtempSync('/tmp/s1831-')
  execFileSync('python3', ['scripts/ci/reader-tiny-pdf.py', `${dir}/pt.json`])
  const j = JSON.parse(fs.readFileSync(`${dir}/pt.json`, 'utf8'))
  expect(Buffer.from(j.capture, 'base64').subarray(0, 5).toString()).toBe('%PDF-')
  expect(j.sha).toMatch(/^[0-9a-f]{64}$/)
})
