// s1530 (S1 consolidated prompt Step 2): the Portal's in-browser course search. It runs off the page's thread, builds a word index over the lean
// course snapshot once, then answers a keyword search with filters and facet counts in a few milliseconds. Pure functions are in searchCore.js.
import { buildIndex, searchIndex } from '../lib/searchCore.js'

let idx = null
self.onmessage = e => {
  const m = e.data || {}
  if (m.type === 'load') {
    const t0 = performance.now()
    idx = buildIndex(m.data)
    self.postMessage({ type: 'loaded', id: m.id, rows: idx.rows.length, ms: Math.round(performance.now() - t0), version: m.data?.version || null })
  } else if (m.type === 'search') {
    if (!idx) { self.postMessage({ type: 'result', id: m.id, error: 'not loaded' }); return }
    const t0 = performance.now()
    const r = searchIndex(idx, m.query || {})
    self.postMessage({ type: 'result', id: m.id, ...r, ms: Math.round((performance.now() - t0) * 100) / 100 })
  }
}
