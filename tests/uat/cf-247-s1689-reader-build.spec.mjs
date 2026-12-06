// Guards: CF-247 s1689. Stored reader D60 evidence and candidate build controls.
import { test, expect } from '@playwright/test'
import { pathToFileURL } from 'node:url'
const { readPageText } = await import(pathToFileURL('supabase/functions/coverage-sweep/page-text.ts').href)
const url = 'https://www.university.example/fees'
for (const [format, page] of [
  ['HTML', '<table><tr><th>Campus</th><th>S1</th><th>S2</th></tr><tr><td>City</td><td></td><td>FT</td></tr></table><a href="https://media.example/fees.pdf">fees</a><a href="https://notmedia.example/no">outside</a>'],
  ['Markdown', '| Campus | S1 | S2 |\n| --- | --- | --- |\n| City | | FT |\n[fees](https://media.example/fees.pdf) [outside](https://notmedia.example/no)']
]) {
  test(format + ' preserves empty semester columns and accepts only approved provider hosts', () => {
    const out = readPageText(page, url, { max_chars: 2000, provider_hosts: ['media.example'] })
    expect(out.tables).toEqual([[['Campus', 'S1', 'S2'], ['City', '', 'FT']]])
    expect(out.tables_truncated).toBe(false)
    expect(out.links).toEqual([{ href: 'https://media.example/fees.pdf', text: 'fees' }])
    expect(readPageText(page, url).links).toEqual([])
  })
}

const { readFields } = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
const feeMapping = { fee: { year_from_page: true }, patterns: { fee_page_year: 'Annual fee AUD ([0-9,]+)' } }
const feeText = 'International students. Annual fee AUD 40,000.'
test('C83 requires an unambiguous matching address and printed title', () => {
  const m = { ...feeMapping, year_context: [{ source: 'url', re: '/{year}/' }] }
  const read = title => readFields(feeText, m, 2027, 'https://example.edu/2027/course', '<title>' + title + '</title>')
  expect(read('Course entry 2027').fee.year_quote).toContain('Course entry 2027')
  expect(read('2026 entry').fee).toBeNull()
  expect(read('2026 and 2027 entry').fee).toBeNull()
  expect(read('Course entry').fee).toBeNull()
})
test('C79 carries the complete verified site receipt and refuses a changed digest', () => {
  const proof = { evidence_id: 'a', sha256: 'a'.repeat(64), quote: 'Indicative fees refer to 2027 entry', source_url: 'https://example.edu/fee-year' }
  const m = { ...feeMapping, year_context: [{ ...proof, source: 'site_page', re: 'fees refer to {year} entry' }] }
  const read = sites => readFields(feeText, m, 2027, 'https://example.edu/course', '', sites)
  expect(read([proof]).fee.year_evidence).toEqual(proof)
  expect(read([]).fee).toBeNull()
  expect(read([{ ...proof, sha256: 'b'.repeat(64) }]).fee).toBeNull()
})
