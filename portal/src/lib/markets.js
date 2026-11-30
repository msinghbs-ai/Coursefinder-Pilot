// s1222: student-country lists put the countries in portal.priority_source_countries first (a G2 setting read through
// portal_settings_v1, India and Nepal at release), then every other country alphabetically. No country is written here.
// s1471 (S7a, FB-8A.02): the quick-select row (pins, then the priority countries, as portal_context_v1 resolves them) and the full list A to Z in which
// every country keeps its place, the quick-select ones included (s1222 removed them from the A to Z list, so Nepal was missing between Nauru and Netherlands).
export function orderMarkets(markets, quick) {
  const list = Array.isArray(markets) ? markets : []
  const codes = (Array.isArray(quick) ? quick : []).map(c => String(c || '').trim().toUpperCase()).filter(Boolean)
  const byCode = new Map(list.map(m => [String(m.code || '').toUpperCase(), m]))
  const pinned = [...new Set(codes)].map(c => byCode.get(c)).filter(Boolean)
  const all = [...list].sort((a, b) => String(a.name || '').localeCompare(String(b.name || ''), 'en'))
  return { pinned, all }
}
