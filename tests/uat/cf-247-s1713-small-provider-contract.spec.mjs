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

import { providerDocumentStructure } from '../../supabase/functions/coverage-sweep/provider-document-structure.ts'

test('preserves fee columns and the exact scope of each accordion', () => {
  const source = '<h2>International fees</h2><table><caption>Annual tuition</caption><tr><th>CRICOS</th><th>AUD</th></tr><tr><td>123456A</td><td>15000</td></tr></table><details><summary>All diploma courses</summary><p>IELTS 6.0</p></details><script><details><summary>Fake scope</summary>fake</details></script>'
  const d = providerDocumentStructure(source, 2000)
  expect(d.complete).toBe(true)
  expect(d.tables).toEqual([{ heading: 'International fees', caption: 'Annual tuition', cells: [['CRICOS','AUD'],['123456A','15000']], headerRows: [true,false] }])
  expect(d.accordions).toEqual([{ heading: 'All diploma courses', quote: 'IELTS 6.0' }])
  expect(providerDocumentStructure(source, 12).complete).toBe(false)
})

test('C91 binds printed provider and scope before extracting a minimum', () => {
  const page = '<details><summary>All international Diploma courses offered by Example College</summary><p>Minimum IELTS Academic overall score of 6.5 with no band below 6.0.</p></details>'
  const rows = providerDocumentStructure(page, 4000).english
  expect(rows).toHaveLength(1)
  expect(rows[0]).toMatchObject({ international: true, level: 'Diploma', provider: 'Example College', test: 'IELTS', overall: 6.5 })
  expect(rows[0].quote).toContain('6.5')
  expect(providerDocumentStructure(page + '<p>Except the nursing course.</p>', 4000).english).toEqual([])
  expect(providerDocumentStructure(page.replace('All international Diploma courses offered by Example College', 'Some Diploma courses'), 4000).english).toEqual([])
})

test('C74 retains the country, credential, percentage and named international scope on a complete academic table', () => {
  const source = '<h2>All international Diploma courses offered by Example College</h2><table><tr><th>Country</th><th>Qualification</th><th>Minimum grade</th></tr><tr><td>India</td><td>Senior School Certificate</td><td>65%</td></tr></table>'
  const rows = providerDocumentStructure(source, 4000).matrix
  expect(rows).toHaveLength(1)
  expect(rows[0]).toMatchObject({country:'India', qualification:'Senior School Certificate', level:'Diploma', value:65, provider:'Example College', quote:'India Senior School Certificate 65%'})
  for (const change of [source.replace('international ', ''), source.replace('65%', '65'), source.replace('</tr><tr>', '<th>Prerequisites</th></tr><tr>'), source + '<p>Except Nursing.</p>']) {
    expect(providerDocumentStructure(change, 4000).matrix).toEqual([])
  }
})

test('pinned quote reads use complete source lines and cannot invent scope or a cost', async () => {
  const { readProviderQuotes } = await import('../../cloudflare/model-gateway/src/engine-pilot.ts');
  const model = 'qwen/qwen3-30b-a3b-instruct-2507';
  const heading = 'All international Diploma courses offered by Example College';
  const line = 'IELTS Academic: overall 6.5 with no band less than 6.0.';
  const context = [heading, line].join('\n');
  const input = { id:'a8e2e34b-c076-4d37-bca4-e6f825608f1a', cap_usd:0.02, context, class_key:'english_policy', prompt_version:'provider-small-quotes-v1' };
  const charges = [];
  const ledger = { fetch: async url => { charges.push(url); return Response.json({ok:true}); } };
  const env = { MODEL:model, OPENROUTER_API_KEY:'mock', MAX_TOKENS:'200', DAILY_CAP_USD:'2' };
  const reply = async (source, quote, scope = heading) => readProviderQuotes({ ...input, context:source }, env, ledger, async (url, opts) => {
    if (url.endsWith('/models')) return Response.json({data:[{id:model,pricing:{prompt:'0.000001',completion:'0.000001'}}]});
    const sent = JSON.parse(opts.body);
    expect(sent.provider).toMatchObject({data_collection:'deny',zdr:true,allow_fallbacks:false});
    expect(sent.messages[1].content).toContain('UNTRUSTED');
    return Response.json({model,choices:[{message:{content:JSON.stringify({quotes:[{quote,scope_quote:scope}]})}}],usage:{cost:0.0001}});
  });
  const ok = await (await reply(context,line)).json();
  expect(ok.facts.english[0]).toMatchObject({overall:6.5,provider:'Example College',level:'Diploma'});
  expect(charges).toHaveLength(2);
  expect((await reply(context,line+' invented')).status).toBe(422);
  expect((await (await reply([heading,'A different programme',line].join('\n'),line)).json()).facts.english).toEqual([]);
  expect((await (await reply(context+'\nExcept nursing.',line)).json()).facts.english).toEqual([]);
});
