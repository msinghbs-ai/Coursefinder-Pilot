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
