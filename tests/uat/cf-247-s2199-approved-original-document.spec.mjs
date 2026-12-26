// Guards: release 231 §6 and 248 §2, Evidence-ApprovedAddress (s2199). An approved original file is one document, never its whole host.
import { test, expect } from '@playwright/test'
import { readProviderDocument } from '../../supabase/functions/ondemand-crawl/provider-document.ts'

const origin = 'https://documents.invalid'
const approved = origin + '/files/fees.pdf?edition=current'
const robots = origin + '/robots.txt'
const pdf = new TextEncoder().encode('%PDF-1.7\nfixture\n%%EOF')

// Proposed final argument for S1 integration: the exact address confirmed
// for this provider by the trusted dispatch. Never infer it from the URL
// requested by a caller. Argument seven is the existing offline transport.
function direct({ url = approved, approval = approved, rules = 'User-agent: *\nAllow: /', redirect } = {}) {
  const calls = []
  const hosts = ['campus.invalid']
  async function transport(address, options) {
    calls.push(address)
    expect(options.redirect).toBe('manual')
    if (address.endsWith('/robots.txt')) return new Response(rules)
    if (redirect && address === approved) return new Response(null, { status: 302, headers: { location: redirect } })
    return new Response(pdf, { headers: { 'content-type': 'application/pdf' } })
  }
  const result = readProviderDocument(url, hosts, 4096, 5000, 3, 'StudySearch', transport, approval)
  return { result, calls, hosts }
}

test('the exact approved file reaches the direct reader without adding a host', async () => {
  const { result, calls, hosts } = direct()
  const doc = await result
  expect(doc.finalUrl).toBe(approved)
  expect(doc.pdf).toEqual(pdf)
  expect(calls).toEqual([robots, approved])
  expect(hosts).toEqual(['campus.invalid'])
})

test('no approval, another file and another edition remain outside the provider hosts', async () => {
  for (const input of [{ approval: null }, { url: origin + '/files/other.pdf' }, { url: approved + '2' }]) {
    const { result, calls } = direct(input)
    await expect(result).rejects.toThrow('OFF_HOST_REDIRECT')
    expect(calls).toEqual([])
  }
})

test('the approved document still respects a robots refusal', async () => {
  const { result, calls } = direct({ rules: 'User-agent: *\nDisallow: /files/' })
  await expect(result).rejects.toThrow('ROBOTS_DISALLOWED')
  expect(calls).toEqual([robots])
})

test('a redirect to a different file on that host stops before the next document request', async () => {
  const { result, calls } = direct({ redirect: '/files/another.pdf' })
  await expect(result).rejects.toThrow('OFF_HOST_REDIRECT')
  expect(calls).toEqual([robots, approved])
})
