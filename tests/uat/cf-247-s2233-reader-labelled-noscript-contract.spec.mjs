// Guards: CF-247 s2233 Reader-LabelledNoscriptBlock (COORD-S1 release 321 §7, approved by name under item 2 of the Platform Admin's 26 Dec 2026 list; release 400 §1; RULE 0 §5 and §7): a labelled page-source noscript block is read as page text only for a university whose mapping names its label (page_source.noscript_keep_patterns); with no key every route reads the stored page exactly as before; offsets stay the stored page's own; a bad pattern keeps nothing.
// Pure fixtures on invented pages (no university's page, label or amount) and a source contract on the container routes and the gateway.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const od = () => import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
const pt = () => import(pathToFileURL('supabase/functions/coverage-sweep/page-text.ts').href)
const OD = fs.readFileSync('supabase/functions/coverage-sweep/ondemand.ts', 'utf8')
const SERVER = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
const GATEWAY = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const DOCKER = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')

// an invented page: a script-off block with a year, two audiences and two amounts in an invented currency, a second unlabelled block, one in a comment
const PAGE = [
  '<html><body><h1>Course Q fees</h1><div id="app"></div>',
  '<noscript><div class="price"><h3>Year 2099</h3><p>Home students</p><p>Visiting students</p><p>Term fee QQQ 1,111</p><p>Whole course fee QQQ 9,999</p></div></noscript>',
  '<noscript><p>Please turn on scripts to use the menu</p></noscript>',
  '<!-- <noscript><p>Term fee QQQ 5,555</p></noscript> -->',
  '<p>Footer</p></body></html>',
].join('\n')
const KEEP = ['^Year [0-9]{4}[\\s\\S]*\\bfee\\b']  // a test label: a block that opens with a year and names a fee

test('off by default: no key, an empty list or a value that is not a list returns the stored page byte for byte; every noscript block is dropped as before', async () => {
  const m = await od()
  for (const k of [undefined, null, [], [''], '^Year', { a: 1 }]) {
    const r = m.keepLabelledNoscript(PAGE, k)
    expect(r.page).toBe(PAGE)
    expect(r).toMatchObject({ status: 'off', kept: 0, dropped: 0, reader: 'labelled-noscript-v1' })
  }
  expect(m.prepareText(PAGE)).not.toContain('QQQ')
})

test('a block whose own text matches the label is read as page text; tags become spaces of the same length; other blocks and comments are not read', async () => {
  const m = await od()
  const r = m.keepLabelledNoscript(PAGE, KEEP)
  expect(r).toMatchObject({ status: 'read', kept: 1, dropped: 1 })
  expect(r.page.length).toBe(PAGE.length)
  // every character outside the two tags is the stored page's own, at the same offset
  const open = PAGE.indexOf('<noscript><div class="price">'), close = PAGE.indexOf('</noscript>', open)
  expect(r.page.slice(0, open)).toBe(PAGE.slice(0, open))
  expect(r.page.slice(open, open + '<noscript>'.length)).toBe(' '.repeat('<noscript>'.length))
  expect(r.page.slice(open + '<noscript>'.length, close)).toBe(PAGE.slice(open + '<noscript>'.length, close))
  expect(r.page.slice(close, close + '</noscript>'.length)).toBe(' '.repeat('</noscript>'.length))
  expect(r.page.slice(close + '</noscript>'.length)).toBe(PAGE.slice(close + '</noscript>'.length))
  const text = m.prepareText(r.page)
  expect(text).toContain('Term fee QQQ 1,111')
  expect(text).toContain('Whole course fee QQQ 9,999')
  expect(text).not.toContain('Please turn on scripts')  // the unlabelled block stays dropped
  expect(text).not.toContain('5,555')  // a noscript inside a comment is never read
})

test('a pattern that does not compile keeps nothing (bad_pattern), and the page is unchanged', async () => {
  const m = await od()
  const r = m.keepLabelledNoscript(PAGE, ['^Year [0-9]{4}', '(unclosed'])
  expect(r).toMatchObject({ status: 'bad_pattern', kept: 0, dropped: 0 })
  expect(r.page).toBe(PAGE)
})

test('one reading: the page text route (D74\'s proof text) and the fields text read the same kept block; without the key both read the page as today', async () => {
  const m = await od(), p = await pt()
  const kept = m.keepLabelledNoscript(PAGE, KEEP).page
  const proof = p.readPageText(kept, 'https://example.invalid/course-q/fees').text
  expect(proof).toContain('Term fee QQQ 1,111')
  expect(m.plainText(kept).includes('Term fee QQQ 1,111')).toBe(true)
  expect(p.readPageText(PAGE, 'https://example.invalid/course-q/fees').text).toBe(p.readPageText(m.keepLabelledNoscript(PAGE, null).page, 'https://example.invalid/course-q/fees').text)
  // a year-named mapping fee pattern (a test mapping) reads the amount from the kept block only
  const map = { patterns: { fee: 'Year 2099[\\s\\S]{0,120}?Whole course fee QQQ ([0-9][0-9,]*)' } }
  expect(m.readFee(m.plainText(kept), map, 2099)?.amount).toBe(9999)
  expect(m.readFee(m.plainText(PAGE), map, 2099)?.amount ?? null).toBeNull()
})

test('source contract: the key is the mapping\'s; every page route of the container reads through it after the SHA-256 check; the gateway sends it; no catalogue value', () => {
  expect(OD).toContain('page_source?: { noscript_keep_patterns?: string[] }')
  expect(OD).toContain('export const NOSCRIPT_KEEP_V1 = "labelled-noscript-v1"')
  expect(SERVER).toContain('import { keepLabelledNoscript, plainText, readFields, type NoscriptKeep } from "./reader/ondemand.ts";')
  expect(SERVER).toContain('const ps = pageSource(raw, j.mapping?.page_source), page = ps.page, text = plainText(page), year = Number(j.fee_year);')
  expect(SERVER).toContain('prepared_page: { ...prepared, ...pageSourceNote(ps) }')
  expect(SERVER).toContain('const ps = pageSource(raw, j.page_source);')
  expect(SERVER).toContain('const ps = pageSource(raw, url.pathname === "/page-meta-v1" ? j.mapping?.page_source : j.page_source), page = ps.page;')
  // the page is decoded for reading only after its bytes passed the SHA-256 check, in each route
  for (const route of ['"/fields-v1"', '"/page-text-v1"', '"/page-meta-v1"']) {
    const at = SERVER.indexOf(`url.pathname === ${route}`)
    const seg = SERVER.slice(at, SERVER.indexOf('catch (e)', at))
    expect(seg.indexOf('SOURCE_HASH_MISMATCH')).toBeGreaterThan(0)
    expect(seg.indexOf('pageSource(raw')).toBeGreaterThan(seg.indexOf('SOURCE_HASH_MISMATCH'))
  }
  expect(GATEWAY).toContain("page_source: (it.provider_id && m.settings?.mappings?.[it.provider_id]?.page_source) || m.settings?.mapping?.page_source || null")
  expect(GATEWAY).toContain('page_source: um?.page_source || null')
  expect(DOCKER).toContain('supabase/functions/coverage-sweep/ondemand.ts')
  const fn = OD.slice(OD.indexOf('export function keepLabelledNoscript('), OD.indexOf('\n}\n', OD.indexOf('export function keepLabelledNoscript(')))
  expect(fn).not.toMatch(/https?:\/\/|\b(19|20)\d{2}\b|\$\s?\d|\b\d{6}[A-Z]\b/)
})
