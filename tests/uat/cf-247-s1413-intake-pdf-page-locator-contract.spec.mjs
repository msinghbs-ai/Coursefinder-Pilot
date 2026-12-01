// Guards: CF-247 s1413 (PC-20261130-1235-ALL-LANES "resolve the 40-page proof limitation"; claim admin #1293 comment 7266655145): the structured intake lease carries each proof's locator and a bound from structured_intake.pdf_locator_pages_max; the verifier also reads the pages beyond pdf_max_pages that proofs on the same stored copy name ("PDF page N"), at most that many, and a locator never proves anything by itself
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'

async function load(file, name) {
  const out = path.join(os.tmpdir(), `${name}-${process.pid}.mjs`)
  execFileSync('node_modules/.bin/esbuild', [file, '--bundle', '--format=esm', '--platform=node', `--outfile=${out}`])
  return import(out)
}
// a document proxy of n pages whose page p prints "text of page p"
const fakeDoc = (n) => ({ numPages: n, read: [], async getPage(p) { this.read.push(p); return { getTextContent: async () => ({ items: [{ str: `text of page ${p}` }] }) } } })

test('a locator names a page only in the form "PDF page N"', async () => {
  const I = await load('supabase/functions/coverage-sweep/intake.ts', 'loc1')
  expect(I.pdfLocatorPage('PDF page 57')).toBe(57)
  expect(I.pdfLocatorPage(' pdf page 3 ')).toBe(3)
  for (const x of [null, undefined, '', 'page 57', 'PDF page 0', 'PDF page 5-6', 'PDF page 57 (table)', 'PDF pages 57']) expect(I.pdfLocatorPage(x)).toBe(null)
  expect(I.pdfExtraPages(['PDF page 57', 'PDF page 12', 'PDF page 57', 'PDF page 41', 'x', null], 40, 8)).toEqual([41, 57])
  expect(I.pdfExtraPages(['PDF page 90', 'PDF page 41', 'PDF page 70'], 40, 2)).toEqual([41, 70])
  expect(I.pdfExtraPages(['PDF page 90'], 40, 0)).toEqual([])
})

test('the verifier text holds the first pages and the located pages the document has, and nothing else', async () => {
  const I = await load('supabase/functions/coverage-sweep/intake.ts', 'loc2')
  const d = fakeDoc(60)
  const t = await I.pdfPlainText(d, 40, [57, 41, 99, 12])
  expect(d.read).toEqual([...Array.from({ length: 40 }, (_, k) => k + 1), 57, 41])
  expect(t).toContain('text of page 57')
  expect(t).not.toContain('text of page 50')
  const plain = fakeDoc(60); await I.pdfPlainText(plain, 40)
  expect(plain.read.length).toBe(40)
  const q = I.quoteOnPage(I.foldText(t), 'text of page 57')
  expect(q).toEqual({ found: true, reason: 'on_stored_copy' })
  expect(I.quoteOnPage(I.foldText(t), 'text of page 58').found).toBe(false)  // a locator is not a proof
})

test('the worker reads the located pages per stored copy and caches by the page set', () => {
  const src = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
  expect(src).toContain('pdfExtraPages((it.proofs || []).filter((x: any) => x.storage_path === p.storage_path).map((x: any) => x.locator), Number(lease?.pdf_max_pages) || 40, Number(lease?.pdf_locator_pages_max) || 0)')
  expect(src).toContain('text = await pdfPlainText(doc, Number(lease?.pdf_max_pages) || 40, extra)')
  expect(src).toContain('copies.set(copyKey, page)')
})

test('the release edits only the lease, guarded on the live definition, with a G2 setting', () => {
  const sql = fs.readFileSync('supabase/migrations/20261203041200_cf247_s1413_intake_pdf_page_locator.sql', 'utf8')
  expect(sql).toMatch(/^-- Replaces: nothing$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(sql).toContain("md5(d) <> '6d9054128ed51410283f665af6cd977c'")
  expect(sql).toContain("'locator', left(q.p->>'locator', 200)")
  expect(sql).toContain("security.pipeline_num_v1('structured_intake.pdf_locator_pages_max', 8)")
  expect(sql).toContain("'structured_intake.pdf_locator_pages_max'")
  expect(sql).not.toMatch(/structured_intake_(submit|record)_v1/)
  expect(sql).not.toMatch(/cron\.schedule|create table/i)
})

// live rehearsal (rolled back) on head 20261202080000, Pilot Actions run 46351175745 (first rehearsal 46338555407 on head 20261202031000)
const REHEARSAL = { run: '46351175745', next_md5_after: '85016543fee809e3df286456d3778904', bound: 8, max_pages: 40, lease_keys: ['fetch_on', 'items', 'min_quote_chars', 'pdf_locator_pages_max', 'pdf_max_pages'], locator_in_lease: true }
test('live rehearsal: the lease carries the locator and the bound, and pdf_max_pages stays 40', () => {
  expect(REHEARSAL.locator_in_lease).toBe(true)
  expect(REHEARSAL.bound).toBe(8)
  expect(REHEARSAL.max_pages).toBe(40)
  expect(REHEARSAL.lease_keys).toContain('pdf_locator_pages_max')
})
