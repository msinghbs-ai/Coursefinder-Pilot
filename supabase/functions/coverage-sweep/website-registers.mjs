import { normaliseCricosProviderWebsite } from '../_shared/cf247-cricos-provider-website.mjs'
// D67. These readers return candidates and the exact registry responses for the evidence store.
// The database evaluates corroboration across authorities and decides whether to adopt a website.
function websiteUrl(value) {
  try {
    const url = new URL(value)
    if (url.protocol !== 'https:' || url.username || url.password || url.port || !url.hostname.includes('.')) return null
    if (!/^[a-z0-9.-]+\.[a-z]{2,}$/i.test(url.hostname)) return null
    url.hash = ''
    return url.href
  } catch {
    return null
  }
}

export function rorCandidates(body, country) {
  const selected = (body?.items ?? []).filter(item => item.chosen === true && item.organization?.status === 'active'
    && item.organization.locations?.some(place => place.geonames_details?.country_code === country))
  const ids = new Set(selected.map(item => item.organization.id))
  if (ids.size !== 1) return []
  const organisation = selected[0].organization
  if (!/^https:\/\/ror\.org\/0[0-9a-z]{8}$/.test(organisation.id)) return []
  const wikidata = (organisation.external_ids ?? []).filter(id => id.type === 'wikidata')
    .flatMap(id => id.all ?? []).filter(id => /^Q[1-9]\d*$/.test(id))
  return [...new Set((organisation.links ?? []).filter(link => link.type === 'website')
    .map(link => websiteUrl(link.value)).filter(Boolean))].map(url => ({ url, authority: 'ror', identifier: organisation.id, wikidata }))
}

function claimValues(entity, property) {
  const claims = (entity?.claims?.[property] ?? []).filter(claim => claim.rank !== 'deprecated' && claim.mainsnak?.snaktype === 'value')
  const preferred = claims.filter(claim => claim.rank === 'preferred')
  return (preferred.length ? preferred : claims).map(claim => claim.mainsnak.datavalue?.value)
}

export function wikidataCandidates(entity, countryEntity, country, identity) {
  if (!/^Q[1-9]\d*$/.test(entity?.id) || !/^Q[1-9]\d*$/.test(countryEntity?.id)) return []
  if (!claimValues(entity, 'P17').some(value => value?.id === countryEntity.id) || !claimValues(countryEntity, 'P297').includes(country)) return []
  const hasProperty = /^P[1-9]\d*$/.test(identity?.property)
  if (hasProperty && (typeof identity.value !== 'string' || !identity.value.trim()
    || !claimValues(entity, identity.property).includes(identity.value))) return []
  if (!hasProperty) {
    const normalise = name => String(name ?? '').normalize('NFKC').trim().replace(/\s+/g, ' ').toLowerCase()
    const labels = Object.values(entity.labels ?? {}).map(label => normalise(label?.value))
    if (!identity?.name || !labels.includes(normalise(identity.name))) return []
  }
  return [...new Set(claimValues(entity, 'P856').map(websiteUrl).filter(Boolean))]
    .map(url => ({ url, authority: 'wikidata', identifier: entity.id, signal: hasProperty ? 'register_host' : 'candidate' }))
}

// The host and route are fixed registry endpoints. Callers retain body (including zero matches) before emitting a signal.
export async function readRorAffiliation(name, country, read) {
  const endpoint = new URL('https://api.ror.org/v2/organizations')
  endpoint.searchParams.set('affiliation', name)
  const response = await read(endpoint.href)
  return { url: endpoint.href, response, candidates: rorCandidates(JSON.parse(response), country) }
}

export async function readWikidataWebsite(entityId, country, identity, read) {
  if (!/^Q[1-9]\d*$/.test(entityId)) throw new Error('A Wikidata entity identifier is required')
  const entityUrl = id => 'https://www.wikidata.org/wiki/Special:EntityData/' + id + '.json'
  const response = await read(entityUrl(entityId))
  const entity = JSON.parse(response)?.entities?.[entityId]
  const countries = [...new Set(claimValues(entity, 'P17').map(value => value?.id).filter(id => /^Q[1-9]\d*$/.test(id)))]
  const evidence = [{ url: entityUrl(entityId), response }]
  for (const id of countries) {
    const source = entityUrl(id)
    const body = await read(source)
    evidence.push({ url: source, response: body })
    const candidates = wikidataCandidates(entity, JSON.parse(body)?.entities?.[id], country, identity)
    if (candidates.length) return { evidence, candidates }
  }
  return { evidence, candidates: [] }
}

export async function searchWikidataNames(name, limit, read) {
  if (!Number.isInteger(limit) || limit < 1 || limit > 50) throw new Error('Invalid Wikidata search limit')
  const endpoint = new URL('https://www.wikidata.org/w/api.php')
  for (const [key, value] of Object.entries({ action: 'wbsearchentities', search: name, language: 'en', type: 'item', format: 'json', limit: String(limit) })) {
    endpoint.searchParams.set(key, value)
  }
  const response = await read(endpoint.href)
  const result = JSON.parse(response)
  if (!Array.isArray(result.search)) throw new Error('Missing Wikidata search results')
  return { url: endpoint.href, response, ids: [...new Set(result.search.map(item => item.id).filter(id => /^Q[1-9]\d*$/.test(id)))].slice(0, limit) }
}


export function dliRegisterWebsites(html, code) {
  const rows = html.match(/<tr\b[\s\S]*?<\/tr>/gi) || []
  const matches = []
  for (const row of rows) {
    const cells = [...row.matchAll(/<t[dh]\b[^>]*>([\s\S]*?)<\/t[dh]>/gi)].map(m => m[1])
    const index = cells.findIndex(cell => cell.replace(/<[^>]*>/g, '').trim() === code)
    if (index < 1) continue
    const urls = [...cells[index - 1].matchAll(/<a\b[^>]*?\shref\s*=\s*(["'])(.*?)\1/gi)]
      .map(([, , href]) => websiteUrl(href)).filter(Boolean)
    matches.push(...urls)
  }
  return [...new Set(matches)]
}

export function nationalRegisterWebsites(csv, file, scanRows) {
  const urls = new Set()
  scanRows(csv, get => {
    if (get(file.code_column).trim().toUpperCase() !== file.code.toUpperCase()) return
    const value = normaliseCricosProviderWebsite(get(file.website_column))
    if (!value) return
    const url = new URL(value)
    url.protocol = 'https:'
    const address = websiteUrl(url.href)
    if (address) urls.add(address)
  })
  return [...urls]
}

// A regulator's navigation and unrelated links cannot supply the institution's website.
export function regulatorWebsite(html, text, registers) {
  const labelled = registers.some(([scheme, id]) => {
    const labels = { cricos: 'CRICOS', rto: 'RTO', ircc_dli: 'DLI', nzqa: 'NZQA', ukprn: 'UKPRN' }
    const label = labels[scheme]
    if (!label || !/^[a-z0-9]+$/i.test(id)) return false
    return new RegExp('\\b' + label + '(?:\\s+(?:provider|registered|registration|number|no|code|id))*[.\\s:#-]*' + id + '\\b', 'i').test(text)
  })
  if (!labelled) return null
  const found = new Set()
  for (const match of html.matchAll(/<a\b([^>]*)>([\s\S]*?)<\/a\s*>/gi)) {
    const href = match[1].match(/\shref\s*=\s*(["'])(.*?)\1/i)?.[2]
    const label = match[2].replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ').trim()
    const preceding = html.slice(Math.max(0, match.index - 220), match.index).replace(/<[^>]*>/g, ' ').trim()
    if (!/^(?:(?:visit|official|provider|institution|organisation)\s+)*(?:web\s?site)(?:\s+link)?$/i.test(label) &&
        !/(?:^|\s)(?:provider\s+)?web\s?site\s*:?\s*$/i.test(preceding)) continue
    const url = websiteUrl(href)
    if (url) found.add(url)
  }
  return found.size === 1 ? [...found][0] : null
}
