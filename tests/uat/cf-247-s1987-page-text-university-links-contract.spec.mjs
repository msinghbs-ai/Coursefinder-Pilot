// Guards: CF-247 s1987 Engine-PageTextUniversityLinks (Platform Admin, approved by name 17 Dec 2026 16:42 AEDT): which links a page reading keeps is reader configuration (rule all.page_links). Set to university_sites, links to the university's own other sites are kept in the same list; unset, every reading is as before; another site's link is never kept
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { readPageText } from '../../supabase/functions/coverage-sweep/page-text.ts'
import { keepsLink, readPageMeta } from '../../supabase/functions/coverage-sweep/page-meta.ts'

const M = fs.readFileSync('supabase/migrations/20261217175400_cf247_s1987_page_text_university_links.sql', 'utf8')
const G = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const URL0 = 'https://www.example.edu/degrees', HOSTS = ['example.edu']
const HTML = `<html><head><title>Degrees</title></head><body><a href="/degrees/arts">Arts</a><a href="https://handbook.example.edu/program/1">Arts (Honours)</a>
<a href="https://college.example.edu/fees">College</a><a href="https://notexample.edu/x">Lookalike</a><a href="https://example.edu.other.org/x">Other</a><a href="mailto:a@example.edu">Mail</a></body></html>`
const MD = '# Degrees\n\n[Arts](/degrees/arts) [Arts (Honours)](https://handbook.example.edu/program/1) [Lookalike](https://notexample.edu/x)'
const hrefs = (r) => r.links.map((l) => l.href)

test('unset: only the page\'s own host, and the reading is the same object as before', () => {
  for (const o of [{}, { link_hosts: undefined }, { link_hosts: [] }]) {
    expect(hrefs(readPageText(HTML, URL0, o))).toEqual(['https://www.example.edu/degrees/arts'])
    expect(readPageText(HTML, URL0, o)).toEqual(readPageText(HTML, URL0))
    expect(hrefs(readPageText(MD, URL0, o))).toEqual(['https://www.example.edu/degrees/arts'])
  }
  expect(readPageMeta(HTML, URL0).links.map((l) => l.href)).toEqual(['https://www.example.edu/degrees/arts'])
})
test('university_sites: the university\'s other sites are kept, in page order and the same shape; another site never is', () => {
  const r = readPageText(HTML, URL0, { link_hosts: HOSTS })
  expect(r.links).toEqual([{ href: 'https://www.example.edu/degrees/arts', text: 'Arts' }, { href: 'https://handbook.example.edu/program/1', text: 'Arts (Honours)' }, { href: 'https://college.example.edu/fees', text: 'College' }])
  expect(r.links_total).toBe(3)
  expect({ ...r, links: 0, links_total: 0 }).toEqual({ ...readPageText(HTML, URL0), links: 0, links_total: 0 })
  expect(hrefs(readPageText(MD, URL0, { link_hosts: HOSTS }))).toEqual(['https://www.example.edu/degrees/arts', 'https://handbook.example.edu/program/1'])
})
test('a host must match whole: a lookalike, an empty entry or a page with no address adds nothing', () => {
  expect(keepsLink('example.edu', 'https://notexample.edu/x', HOSTS)).toBe(false)
  expect(keepsLink('example.edu', 'https://example.edu.other.org/x', HOSTS)).toBe(false)
  expect(keepsLink('example.edu', 'https://other.org/x', ['', null])).toBe(false)
  expect(keepsLink(null, 'https://handbook.example.edu/x', HOSTS)).toBe(false)
  expect(keepsLink('example.edu', 'https://handbook.example.edu/x', ['www.Example.edu'])).toBe(true)
})
test('the gateway gives each item its own university\'s hosts, for the page text and for the prepared page of a field reading', () => {
  expect(G).toContain('it.provider_id && m.settings?.link_hosts?.[it.provider_id] ? { link_hosts: m.settings.link_hosts[it.provider_id] } : {}')
  expect(G.match(/\.\.\.linkOpts \}/g)).toHaveLength(3)
})
test('the choice is a reader rule; the default is same_host; no university, host or address in the migration', () => {
  expect(M).toContain(`'["same_host", "university_sites"]'::jsonb`)
  expect(M).toContain(`security.reader_rule_v1(x.pid, 'all', 'page_links', '"same_host"'::jsonb) #>> '{}' = 'university_sites'`)
  expect(M).toContain('security.provider_hosts_v1(x.pid)')
  expect(M).toContain("<> '9a46901740cd5b5b2fad6492eb4baf8d' then raise exception")
  expect(M).not.toMatch(/insert into pipeline\.reader_rules\b/)
  expect(M).not.toMatch(/https?:\/\/|\.edu\b/)
})
