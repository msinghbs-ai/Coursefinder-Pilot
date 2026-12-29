// Guards: CF-247 s2273 Capture-SpreadsheetAndChoice (named and approved by COORD-S1, release 441 section 2): (a) an original_file capture stores a spreadsheet as the
// file itself, known by its own bytes, under the size, own-site and robots checks a PDF has; (b) a declared page view may choose one option of a list box, and a
// choice that did not report is never stored. Invented files, addresses and pages only.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import vm from 'node:vm'
import { pathToFileURL } from 'node:url'

const M = fs.readFileSync('supabase/migrations/20261217229879_cf247_s2273_capture_spreadsheet.sql', 'utf8')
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

test('a declared choice becomes the engine\'s fixed script; configuration is quoted text, and a wait must follow', async () => {
  const { pageActions, choiceScript } = await load('page.ts')
  const wait = { type: 'wait', milliseconds: 500 }
  expect(pageActions([{ type: 'choose', selector: '#c', value: 'IN' }, wait])).toEqual([{ type: 'executeJavascript', script: choiceScript('#c', 'IN', 0) }, wait])
  const two = pageActions([{ type: 'choose', selector: '#a', value: '1' }, wait, { type: 'click', selector: '#b' }, { type: 'choose', selector: '#c', value: '2' }, wait])
  expect(two.map((a) => a.type)).toEqual(['executeJavascript', 'wait', 'click', 'executeJavascript', 'wait'])
  expect(two[3].script).toContain('"CHOICE_MADE:1"')
  expect(choiceScript('#c', '"); alert(1); ("', 0)).toContain('v = "\\"); alert(1); (\\"";')
  for (const bad of [[{ type: 'choose', selector: '#c', value: 'IN' }], [{ type: 'choose', selector: '#c', value: 'IN' }, { type: 'scroll' }], [{ type: 'choose', selector: '#c' }, wait],
    [{ type: 'choose', selector: '#c', value: 5 }, wait], [{ type: 'choose', selector: '#c', value: '' }, wait], [{ type: 'choose', selector: '#c', value: 'a\nb' }, wait],
    [{ type: 'choose', selector: '<b>', value: 'a' }, wait], [{ type: 'choose', selector: '#c', value: 'a', script: 'x' }, wait], [{ type: 'executeJavascript', script: 'x' }, wait]])
    expect(pageActions(bad), JSON.stringify(bad)).toBeNull()
})

// the smallest page the script needs: one list box, its options and, when wanted, its form
function page({ lists = 1, tag = 'SELECT', disabled = false, options = ['', 'IN', 'NP'], form = false, onchange = () => {} } = {}) {
  const heard = []
  const s = { tagName: tag, disabled, value: '', form: null, options: options.map((value) => ({ value, disabled: value === 'off' })), dispatchEvent: (e) => { heard.push(e.type); if (e.type === 'change') onchange(s) } }
  if (form) s.form = { sent: 0, on: [], addEventListener(_t, fn) { this.on.push(fn) }, submit() { this.sent++ }, requestSubmit() { this.sent++ } }
  return { s, heard, run: (script) => vm.runInNewContext(script, { document: { querySelectorAll: () => Array(lists).fill(s) }, Event: class { constructor(type) { this.type = type } }, Array }) }
}

test('the script chooses exactly one option of exactly one list box, and stops a form the page would send', async () => {
  const { choiceScript } = await load('page.ts')
  const js = choiceScript('#c', 'IN', 0)
  const good = page({ form: true })
  expect(good.run(js)).toBe('CHOICE_MADE:0')
  expect(good.s.value).toBe('IN')
  expect(good.heard).toEqual(['input', 'change'])
  expect(good.s.form.sent).toBe(0)
  const real = page({ form: true, onchange: (s) => s.form.submit() }), sentBefore = real.s.form
  expect(real.run(js)).toBe('CHOICE_SUBMITS:0')
  expect(sentBefore.sent).toBe(0)
  for (const [p, why] of [[{ lists: 0 }, 'CHOICE_NO_LIST:0'], [{ lists: 2 }, 'CHOICE_NO_LIST:0'], [{ tag: 'INPUT' }, 'CHOICE_NO_LIST:0'], [{ disabled: true }, 'CHOICE_NO_LIST:0'],
    [{ options: ['NP'] }, 'CHOICE_NO_OPTION:0'], [{ options: ['IN', 'IN'] }, 'CHOICE_NO_OPTION:0'], [{ onchange: (s) => { s.value = '' } }, 'CHOICE_NOT_KEPT:0']]) expect(page(p).run(js), JSON.stringify(p)).toBe(why)
  expect(page({ options: ['off'] }).run(choiceScript('#c', 'off', 0))).toBe('CHOICE_NO_OPTION:0')
})

test('a capture is kept only when every choice reported; a missing answer refuses it', async () => {
  const { pageActions, choicesMade } = await load('page.ts')
  const wait = { type: 'wait', milliseconds: 5 }
  const two = pageActions([{ type: 'choose', selector: '#a', value: '1' }, wait, { type: 'choose', selector: '#b', value: '2' }, wait])
  expect(choicesMade(two, ['CHOICE_MADE:0', 'CHOICE_MADE:1'])).toBe('')
  expect(choicesMade(two, [{ type: 'string', value: 'CHOICE_MADE:0' }, { type: 'string', value: 'CHOICE_MADE:1' }])).toBe('')
  expect(choicesMade(two, ['CHOICE_MADE:0', 'CHOICE_NO_OPTION:1'])).toBe('CHOICE_NO_OPTION:1')
  expect(choicesMade(two, ['CHOICE_MADE:0'])).toBe('CHOICE_NOT_REPORTED:1')
  expect(choicesMade(two, undefined)).toBe('CHOICE_NOT_REPORTED:0')
  expect(choicesMade([wait], undefined)).toBe('')
  expect(choicesMade(null, undefined)).toBe('')
  const at = IDX.indexOf('const unmade = why ? "" : choicesMade(actions, r?.d?.data?.actions?.javascriptReturns);')
  expect(at).toBeGreaterThan(-1)
  expect(at).toBeLessThan(IDX.indexOf('return { html, markdown: String(r?.markdown || ""), via: "firecrawl"'))
})

test('the migration edits two functions in place, drops nothing and names no university, country or address', () => {
  expect(M).toContain('-- Replaces: public.svc_ondemand_crawl_page_v1, security.page_view_actions_check_v1')
  expect(M).toContain('-- Retires: nothing')
  expect(M).toContain("|| '.xlsx.gz'")
  expect(M).toContain("a->>'type' = 'choose'")
  expect(M).not.toMatch(/^\s*(drop|delete|truncate|insert|update|create\s+table|alter\s+table)\s/im)
  expect(M).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|https?:/)
  expect(T).toContain('CF-DBTEST-PASSED')
})
