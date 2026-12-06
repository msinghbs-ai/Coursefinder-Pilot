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
