// Guards: CF-247 s1497 (Platform Admin 1 Dec 2026 07:29, UCOL: a PDF entry read reuses the container's pages kept under the stored bytes' SHA-256, so a read deferred for time (s1494) is not re-parsed; $0)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const IX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')

test('the kept pages are named by the SHA-256 of the stored bytes and used only when the recorded hash matches', () => {
  expect(IX).toContain('const entryPagesKey = (bodySha: string) => `reader-cache/entry-pdf-pages/${bodySha}.json.gz`;')
  expect(IX).toMatch(/const bodySha = await sha256\(bytes\);/)
  expect(IX).toMatch(/pages: j\?\.source_sha256 === bodySha && Array\.isArray\(j\?\.pages\) \? j\.pages : null/)
})

test('kept pages first, then the container; only the container\'s own answer is kept, and nothing is spent', () => {
  const at = IX.indexOf('const entryPdfPages = async')
  expect(at).toBeGreaterThan(0)
  const fn = IX.slice(at, at + 1400)
  expect(fn.indexOf('keptEntryPages(bytes)')).toBeLessThan(fn.indexOf('burstEntryPages(storagePath, bytes)'))
  expect(fn).toMatch(/if \(Array\.isArray\(routed\)\) \{\s*await c\.storage\.from\("evidence"\)\.upload\(entryPagesKey\(kept\.bodySha\)/)
  expect(fn).not.toMatch(/openrouter|cascadeFetch|svc_fc_spend/i)
})

test('the entry PDF read takes its pages from the new path and records where they came from', () => {
  expect(IX).toContain('const ep = await entryPdfPages(path, b).catch(() => ({ pages: null, via: null })), routed = ep.pages;')
  expect(IX).not.toMatch(/const routed = await burstEntryPages\(path, b\)/)
  expect(IX).toContain('const scopeDiag = { pages_via: ep.via, pages_returned: returned,')
  expect(IX).toContain('const WORKER = "coverage-sweep-worker-v1.0.79"')
})
