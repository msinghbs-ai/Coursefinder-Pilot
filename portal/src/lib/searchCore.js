// s1531: the word index and search behind the Portal's instant results (used by workers/searchIndex.worker.js; kept pure so it can be tested).
// The snapshot comes from public.portal_search_index_v1: fields, a provider list, and one array per course.
const STOP = new Set(['in', 'of', 'the', 'and', 'for', 'a', 'an', 'to', 'at', 'with', 'under', 'over', 'per', 'year', 'years', 'course', 'courses'])
export const words = s => String(s || '').toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '').split(/[^a-z0-9]+/).filter(w => w.length > 1 && !STOP.has(w))

export function buildIndex(data) {
  const f = data?.fields || []
  const at = k => f.indexOf(k)
  const P = (data?.providers || []).map(p => ({ id: p[0], name: p[1] }))
  const rows = (data?.rows || []).map(r => ({
    course_id: r[at('course_id')], title: r[at('title')] || '', provider_ix: r[at('provider')], country: r[at('country')] || '', level: r[at('level')] || '',
    field: r[at('field')] || '', states: r[at('states')] || [], delivery: r[at('delivery')] || [], fee: r[at('fee')] === null ? null : Number(r[at('fee')]),
    currency: r[at('currency')] || '', intake: r[at('intake')] || null, code: r[at('code')] || '',
    // PR-D D3: the year of the fee shown (null when none is held); undefined when the index has no fee_year field yet (an index built before it)
    fee_year: at('fee_year') >= 0 ? (r[at('fee_year')] ?? null) : undefined,
  }))
  const map = new Map()
  rows.forEach((r, i) => {
    const prov = P[r.provider_ix]?.name || ''
    for (const w of new Set([...words(r.title), ...words(prov), ...words(r.field), ...words(r.code)])) {
      let list = map.get(w); if (!list) { list = []; map.set(w, list) } list.push(i)
    }
  })
  const terms = [...map.keys()].sort()
  return { rows, providers: P, map, terms }
}

// every row index whose words start with the term (binary search for the first term with the prefix, then walk while it matches)
function rowsFor(idx, term) {
  const t = idx.terms
  let lo = 0, hi = t.length
  while (lo < hi) { const mid = (lo + hi) >> 1; if (t[mid] < term) lo = mid + 1; else hi = mid }
  const out = new Set()
  for (let i = lo; i < t.length && t[i].startsWith(term); i++) for (const r of idx.map.get(t[i])) out.add(r)
  return out
}

// query: { q, country, level, maxFee, intakeFrom, limit }
export function searchIndex(idx, query) {
  const qs = words(query.q)
  let hit = null
  for (const w of qs) {
    const s = rowsFor(idx, w)
    if (hit === null) hit = s; else { const next = new Set(); for (const r of hit) if (s.has(r)) next.add(r); hit = next }
    if (hit.size === 0) break
  }
  let list = hit === null ? [] : [...hit]
  const facetBase = list
  if (query.country) list = list.filter(i => idx.rows[i].country === query.country)
  if (query.level) list = list.filter(i => idx.rows[i].level === query.level)
  if (Number(query.maxFee) > 0) list = list.filter(i => idx.rows[i].fee !== null && idx.rows[i].fee <= Number(query.maxFee))
  if (query.intakeFrom) list = list.filter(i => idx.rows[i].intake && idx.rows[i].intake >= query.intakeFrom)
  const q0 = qs.join(' ')
  const score = i => { const t = idx.rows[i].title.toLowerCase(); return (q0 && t.startsWith(q0) ? 4 : 0) + qs.filter(w => t.includes(w)).length }
  list.sort((a, b) => score(b) - score(a) || idx.rows[a].title.localeCompare(idx.rows[b].title))
  const facets = { country: {}, level: {} }
  for (const i of facetBase) { const r = idx.rows[i]; facets.country[r.country] = (facets.country[r.country] || 0) + 1; facets.level[r.level] = (facets.level[r.level] || 0) + 1 }
  const limit = Math.max(1, Math.min(Number(query.limit) || 12, 60))  // fixed: a screenful of instant results
  const items = list.slice(0, limit).map(i => { const r = idx.rows[i]; return { ...r, provider_name: idx.providers[r.provider_ix]?.name || '', provider_id: idx.providers[r.provider_ix]?.id || null } })
  return { total: list.length, items, facets }
}
