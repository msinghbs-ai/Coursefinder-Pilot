// s1474 (S1-Portal-UX-Search design §4.5 and §18.3; D-PUX-5 and D-PUX-6): one view of a course search reply, whichever search answered.
// - Which search the Portal calls is the Portal setting search_function_version (toolset portal; 'v1' or 'v2'). v1 stays callable for rollback
//   without a deploy: an absent or unknown value means v1. Nothing here decides which courses match; the database does.
// - v2 replies carry exact[] and alternatives[] (each with its unmet constraints); v1 replies carry exact[] and near_misses[]. Both are shown the same
//   way: exact matches first, then "Not exact matches", always labelled, collapsed by default (portal_search.alternatives_default when sent).
// - removed_kinds (S6c, S1-Portal-Admin-Config §24.7): when the database left personal details out of the search, the screen says so in one line and
//   never repeats what was removed.
export const SEARCH_V1 = 'portal_course_search_v1'
export const SEARCH_V2 = 'portal_course_search_v2'
export const searchFunction = settings => (String(settings?.search_function_version || '').toLowerCase() === 'v2' ? SEARCH_V2 : SEARCH_V1)

export const SORT_LABELS = { best: 'Best match', level_fee: 'Study level, then fee (lowest first)', fee_asc: 'Fee, lowest first', fee_desc: 'Fee, highest first', next_intake: 'Next intake' }
export const PERSONAL_DETAILS_NOTICE = 'We left out something that looked like personal details.'

const arr = v => (Array.isArray(v) ? v : [])
const num = v => (v === null || v === undefined || v === '' || !Number.isFinite(Number(v)) ? null : Number(v))
export const titleCase = t => String(t || '').replace(/\b([a-z])/g, (_, c) => c.toUpperCase())
const unmetText = u => (typeof u === 'string' ? u : u?.text || u?.label || u?.key || '')

export function normaliseReply(d, fn = SEARCH_V1) {
  if (!d || typeof d !== 'object') return null
  const v2 = fn === SEARCH_V2 && (Array.isArray(d.alternatives) || d.exact_total !== undefined || d.statement !== undefined)
  const understood = arr(d.understood)
  // s1479 (FB-4A.11): an exact v2 card says which of the person's filters it meets, in the words of the understood chips
  const labelOf = k => (understood.find(u => u.key === k) || {}).label || ''
  const exact = arr(d.exact).map(c => (v2 && Array.isArray(c?.met) ? { ...c, metLabels: c.met.map(k => (typeof k === 'string' ? labelOf(k) : k?.label || labelOf(k?.key))).filter(Boolean) } : c))
  let alternatives
  if (v2) {
    alternatives = arr(d.alternatives).map(a => {
      const course = a?.course || a
      const unmet = arr(a?.unmet).map(unmetText).filter(Boolean)
      return { ...course, unmet, group: a?.group || null, miss_text: unmet.length ? `Misses: ${unmet.join('; ')}` : '' }
    })
  } else {
    alternatives = arr(d.near_misses).map(n => {
      const course = n?.course || n
      const label = n?.misses ? (understood.find(x => x.key === n.misses) || {}).label || n.misses : ''
      const text = n?.miss_text || course?.miss_text || (label ? `Misses: ${label}` : '')
      return { ...course, unmet: text ? [text.replace(/^Misses:\s*/, '')] : [], group: null, miss_text: text }
    })
  }
  const exactTotal = num(v2 ? d.exact_total : d.total) ?? exact.length
  const alternativesTotal = num(d.alternatives_total) ?? alternatives.length
  const sorts = arr(d.sorts).map(s => (typeof s === 'string' ? { code: s, label: SORT_LABELS[s] || s } : { code: s?.code, label: s?.label || SORT_LABELS[s?.code] || s?.code })).filter(s => s.code)
  return {
    version: v2 ? 'v2' : 'v1',
    understood,
    unresolved: arr(d.unresolved),
    exact,
    exactTotal,
    alternatives,
    alternativesTotal,
    alternativesOpen: d.alternatives_default === 'expanded',
    statement: typeof d.statement === 'string' && d.statement.trim() ? d.statement.trim() : '',
    sort: typeof d.sort === 'string' ? d.sort : (d.sort?.code || ''),
    sorts,
    removedKinds: arr(d.removed_kinds).filter(k => typeof k === 'string' && k),
    // §4.5: what each group of alternatives misses, in the database's order, with its count
    groups: arr(d.alternative_groups).map(g => ({ key: g?.key || '', label: g?.label || g?.key || '', count: num(g?.count) })).filter(g => g.key),
    ranking: typeof d.ranking === 'string' ? d.ranking : '',
  }
}

// a chip the person typed with a spelling correction shows what they typed ("Sydney (you typed Sydne)")
export const chipLabel = c => (c?.corrected && c?.from && String(c.from).toLowerCase() !== String(c.label || '').toLowerCase() ? `${c.label} (you typed ${c.from})` : c?.label || '')

// an unresolved word or place: the database's question, never a guess
const choices = u => [...arr(u?.options), ...arr(u?.candidates)].map(o => (typeof o === 'string' ? o : o?.label || titleCase(o?.value) || '')).filter(Boolean)
export const unresolvedText = u => (typeof u === 'string' ? u : u?.text || (u?.word ? `We could not tell what “${u.word}” means${choices(u).length ? `: did you mean ${choices(u).join(' or ')}?` : '.'}` : ''))

// §4.5 rule 2: alternatives shown under their group headings (in the database's order); any course whose group is not named is listed last
export function groupAlternatives(items, groups) {
  const named = arr(groups).filter(g => g.key)
  if (!named.length) return [{ key: '', label: '', count: null, items: arr(items) }]
  const out = named.map(g => ({ ...g, items: arr(items).filter(c => c.group === g.key) })).filter(g => g.items.length)
  const rest = arr(items).filter(c => !named.some(g => g.key === c.group))
  return rest.length ? [...out, { key: '', label: 'Other courses that miss a filter', count: null, items: rest }] : out
}

// s1477 (§4.4 and board P2A-4): an unclear word is asked about with the database's candidates as choices; choosing one replaces that word in the
// typed search (whole word, any case) and searches again. Nothing is chosen for the person.
const esc = t => String(t).replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
export function unresolvedChoices(u) {
  if (!u || typeof u !== 'object' || !u.word) return []
  return [...arr(u.candidates), ...arr(u.options)].map(o => (typeof o === 'string' ? o : o?.value || o?.label || '')).filter(Boolean).map(v => ({ value: v, label: titleCase(v) }))
}
export function resolveChoice(q, word, value) {
  const re = new RegExp(`(^|[^\\p{L}\\p{N}])${esc(word)}(?=$|[^\\p{L}\\p{N}])`, 'iu')
  return re.test(q) ? q.replace(re, (_, pre) => `${pre}${titleCase(value)}`) : `${q} ${titleCase(value)}`.trim()
}

// s1477 (§4.5 rule 5): exact matches are paged by the server (v2 takes offset; the reply says how many in all). v1 has no paging.
export const canShowMore = (r, shown) => Boolean(r && r.version === 'v2' && r.exactTotal > shown)

