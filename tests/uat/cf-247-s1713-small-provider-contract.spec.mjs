// Guards: CF-247 s1713 scopes small provider reads to first-party documents, stops at challenges and retains exact source bytes.
import { test, expect } from '@playwright/test'
import { readProviderDocument } from '../../supabase/functions/ondemand-crawl/provider-document.ts'

const origin = 'https://college.example'
function source(reply, limit = 1000) {
  const requested = []
  const result = readProviderDocument(origin + '/fees', ['college.example'], limit, 5000, 3, 'StudySearch',
    async (url, init) => {
      requested.push(url)
      expect(init.redirect).toBe('manual')
      if (url.endsWith('/robots.txt')) return new Response('', { status: 404 })
      return reply(url)
    })
  return { requested, result }
}

test('retains exact PDF bytes and HTML on the registered host', async () => {
  const bytes = Uint8Array.from([37, 80, 68, 70, 45, 49, 46, 55, 10, 255])
  const pdf = source(() => new Response(bytes, { headers: { 'content-type': 'application/pdf' } }))
  expect((await pdf.result).pdf).toEqual(bytes)
  const html = '<html lang="en-AU">Admission requirements</html>'
  const page = source(() => new Response(html, { headers: { 'content-type': 'text/html' } }))
  expect(await page.result).toEqual({ finalUrl: origin + '/fees', html })
})

test('refuses challenges, non-English documents, oversized bodies and off-host redirects', async () => {
  for (const [answer, reason, limit] of [
    [new Response('<html><title>Security check</title></html>', { headers: { 'content-type': 'text/html' } }), 'DIRECT_CHALLENGE', 1000],
    [new Response('<html lang="fr"></html>', { headers: { 'content-type': 'text/html' } }), 'NOT_ENGLISH', 1000],
    [new Response('too long', { headers: { 'content-type': 'text/html' } }), 'DOCUMENT_SIZE', 2],
    [new Response(null, { status: 302, headers: { location: 'https://other.example/fees' } }), 'OFF_HOST_REDIRECT', 1000],
    [new Response('denied', { status: 403 }), 'DIRECT_HTTP_403', 1000],
  ]) {
    const { requested, result } = source(() => answer, limit)
    await expect(result).rejects.toThrow(reason)
    expect(requested).toEqual([origin + '/robots.txt', origin + '/fees'])
  }
})
