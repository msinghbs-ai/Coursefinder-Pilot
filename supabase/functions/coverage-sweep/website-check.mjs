// D67 examines visible provider identifiers and identity on a retained HTTPS page.
const registerLabels = {
  cricos: 'CRICOS', ircc_dli: 'DLI', nzqa: 'NZQA', rto: 'RTO', ukprn: 'UKPRN',
}
const words = value => String(value ?? '').normalize('NFKC').toLowerCase()
  .replace(/[^\p{L}\p{N}]+/gu, ' ').trim()
const containsWords = (text, value) => Boolean(value) && (' ' + words(text) + ' ').includes(' ' + words(value) + ' ')

export function websiteCheckProof({ url, host, text, title, registers, names, city, postcode, country, directory }) {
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
  return {
    printed_identifier: printed.length > 0, matched_registers: printed,
    name: names.some(name => containsWords(title, name)),
    contact: Boolean(city && postcode && containsWords(text, city) && containsWords(text, postcode)),
    country_suffix: /^[a-z]{2}$/.test(suffix) && host.endsWith('.' + (suffix === 'gb' ? 'uk' : suffix)),
    https_redirect: true, directory: Boolean(directory),
  }
}
