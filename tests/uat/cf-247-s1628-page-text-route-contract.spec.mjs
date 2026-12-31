// Guards: CF-247 s1628 (COORD-20261205-067 (2a)): the page_text_v1 reader route returns, for any stored page and with no AI, the prepared page text (capped by the setting page_text.max_chars, full length reported), the title, the h1 to h3 headings, the same-host links with anchor text and the printed CRICOS codes, for HTML and markdown captures; submit accepts the route for any stored evidence and open accepts it; the route list constraint is widened only by the Platform Admin's paste file
// CF-247 s1628. supabase/migrations/20261213078600_cf247_s1628_page_text_route.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { readPageText, isMarkdown, PAGE_TEXT_V1 } from '../../supabase/functions/coverage-sweep/page-text.ts'

const M = fs.readFileSync('supabase/migrations/20261213078600_cf247_s1628_page_text_route.sql', 'utf8')
const S = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
const D = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')
const G = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const HTML = `<html><head><title>Bachelor of Nursing | Example University</title><script>var x="999999Z"</script></head><body>
<nav><a href="/study/degrees/">Degrees</a> <a href="https://other.org/x">Other</a></nav><h1>Bachelor of Nursing</h1><p>CRICOS code: 012345A. Study &amp; practise.</p>
<h2>Entry requirements</h2><p>IELTS 7.0 overall</p><h3>Scholarships</h3><h4>Not returned</h4>
<a href="/study/degrees/nursing#fees">Fees</a><a href="/study/degrees/nursing">Nursing again</a><table><tr><td>2027</td><td>A$40,000</td></tr></table></body></html>`
const MD = `# Master of Data Science\n\nCRICOS 098765B\n\n## Fees\n\nSee [fee list](/fees/2027) and [external](https://x.org/y) and ![img](/a.png)\n\n### Intakes\nFebruary`

test('HTML: text, title, h1 to h3, same-host links (fragment dropped, once), printed codes (not script text), cap reported', () => {
  const r = readPageText(HTML, 'https://www.example.edu.au/study/degrees/nursing', { max_chars: 60 })
  expect(r.reader).toBe(PAGE_TEXT_V1)
  expect(r.format).toBe('html')
  expect(r.title).toBe('Bachelor of Nursing | Example University')
  expect(r.headings).toEqual([{ text: 'Bachelor of Nursing', level: 1 }, { text: 'Entry requirements', level: 2 }, { text: 'Scholarships', level: 3 }])
  expect(r.links).toEqual([{ href: 'https://www.example.edu.au/study/degrees/', text: 'Degrees' }, { href: 'https://www.example.edu.au/study/degrees/nursing', text: 'Fees' }])
  expect(r.codes.map((c) => c.code)).toEqual(['012345A'])
  expect(r.text.length).toBe(60)
  expect(r.text_truncated).toBe(true)
  expect(r.text_chars).toBeGreaterThan(60)
  expect(readPageText(HTML, 'https://www.example.edu.au/x', {}).text).toContain('2027 A$40,000')
  expect(readPageText('<html><body><!-- nav --><p>Overview</p>--></body></html>', null, {}).text).not.toContain('nav')
})

test('markdown: headings and links read from markdown; images are not links; codes from the text', () => {
  expect(isMarkdown(MD)).toBe(true)
  const m = readPageText(MD, 'https://uni.example.edu/courses/mds', {})
  expect(m.format).toBe('markdown')
  expect(m.title).toBe('Master of Data Science')
  expect(m.headings.map((h) => h.level)).toEqual([1, 2, 3])
  expect(m.links).toEqual([{ href: 'https://uni.example.edu/fees/2027', text: 'fee list' }])
  expect(m.codes.map((c) => c.code)).toEqual(['098765B'])
  expect(m.text_truncated).toBe(false)
})

test('the container serves /page-text-v1 from the copied module; the gateway passes the job options and page address', () => {
  expect(S).toContain('import { readPageText } from "./reader/page-text.ts";')
  expect(S).toContain('if (req.method === "POST" && url.pathname === "/page-text-v1") {')
  expect(D).toContain('COPY supabase/functions/coverage-sweep/page-text.ts ./reader/')
  // s2233 adds the item's university's page_source key beside the job options; s2311 its closing-date layouts, where it has them
  expect(G).toContain('body: JSON.stringify({ url: it.page_url || null, opts: m.settings?.page_text || {}, page_source: (it.provider_id && m.settings?.mappings?.[it.provider_id]?.page_source) || m.settings?.mapping?.page_source || null,\n')
  expect(G).toContain('...(it.provider_id && m.settings?.closing_rows?.[it.provider_id] ? { closing_rows: m.settings.closing_rows[it.provider_id] } : {}), capture: b64 }) });')
})

test('submit and open accept the route; options from the setting; the constraint is left to the paste file', () => {
  expect(M).toContain("<> '24176f20a32fb39ab51cda9a8ddf788f' then")
  expect(M).toContain("<> '1d88ab2d781977470ed187129e23c460' then")
  expect(M).toContain("'description_summary_v1', 'page_text_v1') then raise exception 'INVALID_INPUT: unknown route %'")
  expect(M).toContain("'description_summary_v1', 'page_text_v1') then 'HELD:UNKNOWN_ROUTE'")
  expect(M).toContain("jsonb_build_object('max_chars', security.pipeline_num_v1('page_text.max_chars', 100000)::int)")
  expect(M).toContain("('pipeline', 'page_text.max_chars',")
  expect(M).not.toMatch(/^\s*alter table pipeline\.reader_jobs/im)
  expect(M.match(/not found once'; end if;/g)).toHaveLength(3)
})
