// Guards: CF-247 s2273 Capture-Spreadsheet (COORD-S1 releases 441 section 2 and 447 section 4): an original_file capture stores a spreadsheet as the
// file itself, known by its own bytes, under the size, own-site and robots checks
// a PDF has. Invented files and addresses only.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const M = fs.readFileSync('tests/fixtures/migration-parts/reader_build_20261230/20261217230608_cf247_s2273_capture_spreadsheet.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/s2273_capture_spreadsheet.sql', 'utf8')
const IDX = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')
const load = (f) => import(pathToFileURL(`supabase/functions/ondemand-crawl/${f}`).href)

// a zip file of the named entries (stored, empty), as the format's own records
function zip(names, { flag = 0, comment = '' } = {}) {
  const local = [], central = []
  let at = 0
  for (const n of names) {
    const b = Buffer.from(n), l = Buffer.alloc(30), c = Buffer.alloc(46)
    l.writeUInt32LE(0x04034b50, 0); l.writeUInt16LE(flag, 6); l.writeUInt16LE(b.length, 26)
    c.writeUInt32LE(0x02014b50, 0); c.writeUInt16LE(flag, 8); c.writeUInt16LE(b.length, 28); c.writeUInt32LE(at, 42)
    local.push(l, b); central.push(c, b); at += 30 + b.length
  }
  const dir = Buffer.concat(central), end = Buffer.alloc(22)
  end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(names.length, 8); end.writeUInt16LE(names.length, 10)
  end.writeUInt32LE(dir.length, 12); end.writeUInt32LE(at, 16); end.writeUInt16LE(comment.length, 20)
  return new Uint8Array(Buffer.concat([...local, dir, end, Buffer.from(comment)]))
}
const BOOK = ['[Content_Types].xml', '_rels/.rels', 'xl/workbook.xml', 'xl/worksheets/sheet1.xml']
const answers = (files) => async (u) => {
  const f = files[new URL(u).pathname]
  return f ? new Response(f.body, { status: f.status ?? 200, headers: f.headers ?? {} }) : new Response('', { status: 404 })
}
const read = async (files, { path = '/list.xlsx', limit = 100000, sheets = true } = {}) => {
  const { readProviderDocument } = await load('provider-document.ts')
  return readProviderDocument(`https://uni.example${path}`, ['uni.example'], limit, 1000, 2, 'test', answers(files), sheets)
}

test('a spreadsheet is known by its own bytes; another zip, a macro book, an encrypted or a cut file is not one', async () => {
  const { isSpreadsheet } = await load('provider-document.ts')
  expect(isSpreadsheet(zip(BOOK))).toBe(true)
  expect(isSpreadsheet(zip(BOOK, { comment: 'a comment' }))).toBe(true)
  expect(isSpreadsheet(zip(['[Content_Types].xml', 'word/document.xml']))).toBe(false)
  expect(isSpreadsheet(zip(['a.txt']))).toBe(false)
  expect(isSpreadsheet(zip([...BOOK, 'xl/vbaProject.bin']))).toBe(false)
  expect(isSpreadsheet(zip([...BOOK, 'xl/macrosheets/sheet1.xml']))).toBe(false)
  expect(isSpreadsheet(zip(BOOK, { flag: 1 }))).toBe(false)
  const whole = zip(BOOK)
  expect(isSpreadsheet(whole.subarray(0, whole.length - 30))).toBe(false)
  expect(isSpreadsheet(new TextEncoder().encode('<html>xl/workbook.xml</html>'))).toBe(false)
  expect(isSpreadsheet(new Uint8Array(0))).toBe(false)
})

test('the document read returns the file unchanged, whatever type the server names, and only where the caller stores spreadsheets', async () => {
  const body = zip(BOOK)
  for (const type of ['application/octet-stream', 'text/html']) {
    const d = await read({ '/list.xlsx': { body, headers: { 'content-type': type } } })
    expect(Buffer.from(d.sheet).equals(Buffer.from(body))).toBe(true)
    expect(d.pdf).toBeUndefined()
    expect(d.html).toBe('')
  }
  await expect(read({ '/list.xlsx': { body, headers: { 'content-type': 'application/octet-stream' } } }, { sheets: false })).rejects.toThrow('DOCUMENT_TYPE')
  await expect(read({ '/list.xlsx': { body: zip(['a.txt']), headers: { 'content-type': 'application/zip' } } })).rejects.toThrow('DOCUMENT_TYPE')
})

test('the size limit, robots.txt and the own-site rule hold as they do for a PDF', async () => {
  const body = zip(BOOK), f = { body, headers: { 'content-type': 'application/octet-stream' } }
  await expect(read({ '/list.xlsx': f }, { limit: 50 })).rejects.toThrow('DOCUMENT_SIZE')
  await expect(read({ '/robots.txt': { body: 'User-agent: *\nDisallow: /list' }, '/list.xlsx': f })).rejects.toThrow('ROBOTS_DISALLOWED')
  await expect(read({ '/list.xlsx': { body: null, status: 302, headers: { location: 'https://other.example/list.xlsx' } } })).rejects.toThrow('OFF_HOST_REDIRECT')
})

test('the capture: both routes keep the file, and it is stored under its own ending', () => {
  expect(IDX).toContain('readProviderDocument(url, hosts, maxBytes, DIRECT_TIMEOUT_MS, COOKIE_MAX_HOPS, UA, fetch, true);')
  expect(IDX.match(/UA, fetch, true\)/g)).toHaveLength(1)
  expect(IDX.indexOf('if (bytes.length > maxBytes) return fail("DOCUMENT_SIZE");')).toBeLessThan(IDX.indexOf('if (isSpreadsheet(bytes)) return'))
  expect(IDX).toContain('.${cap.pdf ? "pdf" : cap.sheet ? "xlsx" : "html"}.gz`;')
})

test('the migration edits one function in place, drops nothing and names no university, country or address', () => {
  expect(M).toContain('-- Replaces: public.svc_ondemand_crawl_page_v1 (two places')
  expect(M).toContain('-- Retires: nothing')
  expect(M).toContain("|| '.xlsx.gz'")
  expect(IDX + fs.readFileSync('supabase/functions/ondemand-crawl/page.ts', 'utf8')).not.toMatch(/type: "executeJavascript"/)  // release 447 section 4: no script step
  expect(M).not.toMatch(/^\s*(drop|delete|truncate|insert|update|create\s+table|alter\s+table)\s/im)
  expect(M).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|https?:/)
  expect(T).toContain('CF-DBTEST-PASSED')
})
