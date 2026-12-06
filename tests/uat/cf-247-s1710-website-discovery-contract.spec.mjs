// Guards: D67 uses country-matched official registry records and separately retained evidence for independent website signals.
import { test, expect } from '@playwright/test'
import { readRorAffiliation, readWikidataWebsite } from '../../supabase/functions/coverage-sweep/website-registers.mjs'

test('ROR requires one chosen active affiliation in the same country', async () => {
  const item = { chosen: true, organization: { id: 'https://ror.org/012345678', status: 'active',
    locations: [{ geonames_details: { country_code: 'AU' } }], links: [{ type: 'website', value: 'https://campus.example.edu/' }] } }
  const reader = items => async url => {
    expect(new URL(url).searchParams.get('affiliation')).toBe('Example & College')
    return JSON.stringify({ items })
  }
  const run = (items, country = 'AU') => readRorAffiliation('Example & College', country, reader(items))
  expect((await run([item])).candidates[0].url).toBe('https://campus.example.edu/')
  expect((await run([{ ...item, chosen: false }])).candidates).toEqual([])
  expect((await run([item], 'CA')).candidates).toEqual([])
  expect((await run([item, { ...item, organization: { ...item.organization, id: 'https://ror.org/098765432' } }])).candidates).toEqual([])
})

test('Wikidata proves register identity and country before reporting its preferred P856 website', async () => {
  const claim = (value, rank = 'normal') => ({ rank, mainsnak: { snaktype: 'value', datavalue: { value } } })
  const fixture = { Q1: { id: 'Q1', claims: { P17: [claim({ id: 'Q2' })], P6782: [claim('012345678')],
    P856: [claim('https://old.example.edu', 'deprecated'), claim('https://campus.example.edu', 'preferred')] } },
    Q2: { id: 'Q2', claims: { P297: [claim('AU')] } } }
  const read = async url => {
    const parsed = new URL(url)
    expect(parsed.hostname).toBe('www.wikidata.org')
    const id = parsed.pathname.split('/').at(-1).split('.')[0]
    return JSON.stringify({ entities: { [id]: fixture[id] } })
  }
  const examine = (country, value) => readWikidataWebsite('Q1', country, { property: 'P6782', value }, read)
  const found = await examine('AU', '012345678')
  expect(found.evidence).toHaveLength(2)
  expect(found.candidates.map(c => c.url)).toEqual(['https://campus.example.edu/'])
  expect((await examine('CA', '012345678')).candidates).toEqual([])
  expect((await examine('AU', '099999999')).candidates).toEqual([])
})

test('an independent Wikidata name match yields a candidate only after checking the country', async () => {
  const { searchWikidataNames, wikidataCandidates } = await import('../../supabase/functions/coverage-sweep/website-registers.mjs')
  const search = await searchWikidataNames('Example College', 2, async url => {
    expect(new URL(url).searchParams.get('search')).toBe('Example College')
    return JSON.stringify({ search: [{ id: 'Q3' }, { id: 'Q3' }, { id: 'x' }, { id: 'Q4' }, { id: 'Q5' }] })
  })
  expect(search.ids).toEqual(['Q3', 'Q4'])
  const claim = value => ({ mainsnak: { snaktype: 'value', datavalue: { value } } })
  const entity = { id: 'Q3', labels: { en: { value: 'Example College' } }, claims: { P17: [claim({ id: 'Q8' })], P856: [claim('https://college.edu.au')] } }
  const country = { id: 'Q8', claims: { P297: [claim('AU')] } }
  expect(wikidataCandidates(entity, country, 'AU', { name: 'Example College' })[0].signal).toBe('candidate')
  expect(wikidataCandidates(entity, country, 'CA', { name: 'Example College' })).toEqual([])
  expect(wikidataCandidates(entity, country, 'AU', { name: 'A different college' })).toEqual([])
})

test('only the matching labelled identifier on an owned HTTPS page provides hard website proof', async () => {
  const { websiteCheckProof } = await import('../../supabase/functions/coverage-sweep/website-check.mjs')
  const input = { url: 'https://www.example.edu.au/', host: 'example.edu.au', names: ['Example College', null],
    title: 'Example College | Home', registers: [['cricos', '00123A']], city: 'Sydney', postcode: '2000',
    text: 'Example College, Sydney 2000. CRICOS Provider Code: 00123A', country: 'AU', directory: false }
  expect(websiteCheckProof(input)).toMatchObject({ printed_identifier: true, name: true, contact: true, country_suffix: true })
  for (const text of ['Course ID 00123A', 'CRICOS 00123AB', 'CRICOS 000123A', 'RTO code 00123A']) {
    expect(websiteCheckProof({ ...input, text }).printed_identifier).toBe(false)
  }
  expect(websiteCheckProof({ ...input, url: 'https://example.edu.au.directory.example/' })).toBeNull()
  expect(websiteCheckProof({ ...input, title: 'Just a moment...' })).toBeNull()
  expect(websiteCheckProof({ ...input, title: 'Example Collegeville' }).name).toBe(false)
})

test('a national register website must come from the configured field on the exact provider row', async () => {
  const { nationalRegisterWebsites } = await import('../../supabase/functions/coverage-sweep/website-registers.mjs')
  const rows = [{ Id: '004A', Website: 'college.edu.au' }, { Id: '004A', Website: 'http://college.edu.au/' },
    { Id: '004AB', Website: 'other.edu.au' }, { Id: '004A', Website: 'missing://host.invalid' }]
  const scan = (_, visit) => rows.forEach(row => visit(key => row[key]))
  expect(nationalRegisterWebsites('', { code: '004A', code_column: 'Id', website_column: 'Website' }, scan))
    .toEqual(['https://college.edu.au/'])
})

test('retained English institutional identity pages can establish declared names and exact contact details', async () => {
  const { websiteCheckProof } = await import('../../supabase/functions/coverage-sweep/website-check.mjs')
  const input = { url: 'https://sample.edu/contact', host: 'sample.edu', names: ['Example College'], registers: [],
    city: '', postcode: '', country: 'AU', title: 'Contact', directory: false, email: 'desk@example.edu',
    phone: '02 9456 7890', text: 'Call 02 9456 7890', html: '<meta content="Example College" property="og:site_name">' }
  expect(websiteCheckProof(input)).toMatchObject({ name: true, contact: true })
  const structured = '<script type="application/ld+json">{"@graph":[{"@type":"CollegeOrUniversity","name":"Example College"}]}</script>'
  expect(websiteCheckProof({ ...input, html: structured, text: 'Enquiries at DESK@example.edu' })).toMatchObject({ name: true, contact: true })
  expect(websiteCheckProof({ ...input, html: structured.replace('CollegeOrUniversity', 'Product'), text: 'newdesk@example.edu' }))
    .toMatchObject({ name: false, contact: false })
})

test('IRCC contributes only the institution-name link next to the exact DLI number', async () => {
  const { dliRegisterWebsites } = await import('../../supabase/functions/coverage-sweep/website-registers.mjs')
  const html = '<tr><td><a href="https://sample.ca/">Sample</a></td><td>O12345678901</td><td><a href="https://city.ca/">City</a></td></tr>'
  expect(dliRegisterWebsites(html, 'O12345678901')).toEqual(['https://sample.ca/'])
  expect(dliRegisterWebsites(html, 'O1234567890')).toEqual([])
})

test('the regulator must print the matching register code and identify exactly one institution website', async () => {
  const { regulatorWebsite } = await import('../../supabase/functions/coverage-sweep/website-registers.mjs')
  const html = '<p>CRICOS code 00123A</p><p>Website: <a href="https://campus.edu.au/">Campus</a></p><a href="https://other.edu.au/">News</a>'
  expect(regulatorWebsite(html, 'CRICOS code 00123A', [['cricos','00123A']])).toBe('https://campus.edu.au/')
  expect(regulatorWebsite(html, 'CRICOS code 00123AB', [['cricos','00123A']])).toBeNull()
  expect(regulatorWebsite(html + '<a href="https://other.edu.au/">Official website</a>', 'CRICOS code 00123A', [['cricos','00123A']])).toBeNull()
})
