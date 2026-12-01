// s1480 (FB-3.3-01, "compare selections not kept"): the saved courses a person ticks to compare. Kept in this browser tab (session
// storage) so the ticks survive opening another screen and coming back; they are never sent to the server. A light convenience, so every
// read and write is guarded: a blocked store simply means nothing is ticked. The limit is the database's compare_courses_max (G2), passed in.
const KEY = 'studysearch-portal-compare'

export function makeCompare(storage) {
  const read = () => { try { const v = JSON.parse(storage.getItem(KEY) || '[]'); return Array.isArray(v) ? v.filter(x => typeof x === 'string' && x) : [] } catch { return [] } }
  const write = ids => { try { storage.setItem(KEY, JSON.stringify(ids)) } catch { /* blocked store: the ticks last for this page only */ } }
  return {
    read,
    write,
    // keep only ticks for courses still saved, and never more than the limit (a lowered limit trims the oldest ticks last)
    keep(ids, savedIds, max) { const out = ids.filter(id => savedIds.has(id)); return max > 0 ? out.slice(0, max) : out },
    flip(ids, id, max) { return ids.includes(id) ? ids.filter(x => x !== id) : (max > 0 && ids.length >= max ? ids : [...ids, id]) },
  }
}

export const compareStore = makeCompare({
  getItem: k => { try { return sessionStorage.getItem(k) } catch { return null } },
  setItem: (k, v) => sessionStorage.setItem(k, v),
})
