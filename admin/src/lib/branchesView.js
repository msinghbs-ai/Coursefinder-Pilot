// Portal › Branches & teams: pure display rules (no browser or network code). The rows come from public.portal_branches_v1.
export const KIND_LABEL = { office: 'Office', partner: 'Partner office', subagent: 'Subagent office' }

export const branchAddress = b => [b?.street, b?.suburb_city, [b?.state, b?.postcode].filter(Boolean).join(' ')].filter(Boolean).join(', ')

export function filterBranches(branches, q) {
  const f = String(q || '').trim().toLowerCase()
  const list = Array.isArray(branches) ? branches : []
  if (!f) return list
  return list.filter(b => [b.name, b.code, b.suburb_city, b.state, b.country_name].some(v => String(v || '').toLowerCase().includes(f)))
}

// One group per country, in the server's order (country, head office first, then name).
export function groupBranches(branches) {
  const out = []
  const at = new Map()
  for (const b of Array.isArray(branches) ? branches : []) {
    const k = b.country_code || '—'
    if (!at.has(k)) { at.set(k, out.length); out.push({ country_code: k, country_name: b.country_name || k, items: [] }) }
    out[at.get(k)].items.push(b)
  }
  return out
}

// Options for a branch picker (Invite a person): head offices first within each country, labelled with the country.
export const branchOptions = branches => groupBranches(branches).flatMap(g => g.items.map(b => ({ id: b.id, label: `${b.name} (${g.country_name})` })))
