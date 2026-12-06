// D67 examines visible provider identifiers and identity on a retained HTTPS page.
const registerLabels = {
  cricos: 'CRICOS', ircc_dli: 'DLI', nzqa: 'NZQA', rto: 'RTO', ukprn: 'UKPRN',
}
const words = value => String(value ?? '').normalize('NFKC').toLowerCase()
  .replace(/[^\p{L}\p{N}]+/gu, ' ').trim()
const containsWords = (text, value) => Boolean(value) && (' ' + words(text) + ' ').includes(' ' + words(value) + ' ')

function declaredNames(html) {
  const found = []
  for (const [tag] of html.matchAll(/<meta\b[^>]*>/gi)) {
    const attrs = Object.fromEntries([...tag.matchAll(/\s([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g)]
      .map(([, key, a, b]) => [key.toLowerCase(), a ?? b]))
    if (attrs.property?.toLowerCase() === 'og:site_name' && attrs.content) found.push(attrs.content)
  }
  for (const [, attrs, json] of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi)) {
    if (!/\btype\s*=\s*(["'])application\/ld\+json\1/i.test(attrs)) continue
    try {
      const data = JSON.parse(json)
      const nodes = Array.isArray(data) ? data : [data, ...(Array.isArray(data?.['@graph']) ? data['@graph'] : [])]
      for (const node of nodes) {
        if (typeof node?.name === 'string' && [node['@type']].flat().some(t =>
          ['Organization', 'EducationalOrganization', 'CollegeOrUniversity'].includes(t))) found.push(node.name)
      }
    } catch { /* An invalid structured declaration supplies no evidence. */ }
  }
  return found
}

export function websiteCheckProof({ url, host, text, title, registers, names, city, postcode, phone, email, country, directory, html = '' }) {
  let final
  try { final = new URL(url) } catch { return null }
  if (final.protocol !== 'https:' || final.hostname.replace(/^www\./, '') !== host ||
      final.port || final.username || final.password || !text.trim()) return null
  if (/just a moment|access denied|attention required|verify (?:that )?you are human|checking your browser|page not found|^404\b/i.test(title) ||
      /verify (?:that )?you are human|performing security verification/i.test(text)) return null
  const printed = registers.filter(([scheme, code]) => {
    const label = registerLabels[String(scheme).toLowerCase()]
    if (!label || !/^[a-z0-9]+$/i.test(code)) return false
    return new RegExp('\\b' + label + '(?:\\s+(?:registered|provider|registration|number|no|code|id))*[.\\s:#-]*' + code + '\\b', 'i').test(text)
  })
  const suffix = String(country || '').toLowerCase()
  const identifiers = [title, ...declaredNames(html)]
  const emailMatch = typeof email === 'string' && (text.match(/[\w.!#$%&'*+/=?^_`{|}~-]+@[\w.-]+\.[a-z]{2,}/gi) || [])
    .some(value => value.toLowerCase() === email.trim().toLowerCase())
  const digits = value => String(value || '').replace(/\D/g, '')
  const contactPhone = digits(phone)
  const phoneMatch = contactPhone.length >= 7 && (text.match(/\+?\d[\d(). -]{5,}\d/g) || [])
    .some(value => digits(value) === contactPhone)
  return {
    printed_identifier: printed.length > 0, matched_registers: printed,
    name: names.some(name => identifiers.some(value => containsWords(value, name))),
    contact: Boolean(emailMatch || phoneMatch || (city && postcode && containsWords(text, city) && containsWords(text, postcode))),
    country_suffix: /^[a-z]{2}$/.test(suffix) && host.endsWith('.' + (suffix === 'gb' ? 'uk' : suffix)),
    https_redirect: true, directory: Boolean(directory),
  }
}
