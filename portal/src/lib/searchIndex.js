import { useEffect, useState } from 'react'
import { rpc } from './api.js'

// s1530 (S1 consolidated prompt Step 2; Platform Admin 05:2x: signed-in only): the Portal's copy of the course index. The version is read first
// (public.portal_search_index_version_v1); a copy of that version kept in this browser (IndexedDB) is used as it is, otherwise the snapshot is
// read once (public.portal_search_index_v1, signed in) and kept. A Web Worker searches it. Any failure leaves the full search alone.
const DB = 'studysearch-portal', STORE = 'kv', KEY = 'course-index'
const idb = () => new Promise((resolve, reject) => { const r = indexedDB.open(DB, 1); r.onupgradeneeded = () => r.result.createObjectStore(STORE); r.onsuccess = () => resolve(r.result); r.onerror = () => reject(r.error) })
async function idbGet(k) { try { const db = await idb(); return await new Promise(res => { const t = db.transaction(STORE).objectStore(STORE).get(k); t.onsuccess = () => res(t.result || null); t.onerror = () => res(null) }) } catch { return null } }
async function idbPut(k, v) { try { const db = await idb(); await new Promise(res => { const t = db.transaction(STORE, 'readwrite').objectStore(STORE).put(v, k); t.onsuccess = res; t.onerror = res }) } catch { /* private mode: kept for this page only */ } }

let ready = null, worker = null, seq = 0
const waiting = new Map()

export function loadIndex() {
  if (ready) return ready
  ready = (async () => {
    const v = await rpc('portal_search_index_version_v1')
    if (!v?.on) return null
    let data = null
    const kept = await idbGet(KEY)
    if (kept?.version === v.version) data = kept.data
    else {
      data = await rpc('portal_search_index_v1')
      if (!data?.on || !Array.isArray(data.rows)) return null
      await idbPut(KEY, { version: data.version, data })
    }
    worker = new Worker(new URL('../workers/searchIndex.worker.js', import.meta.url), { type: 'module' })
    worker.onmessage = e => { const done = waiting.get(e.data?.id); if (done) { waiting.delete(e.data.id); done(e.data) } }
    const id = ++seq
    const loaded = await new Promise(res => { waiting.set(id, res); worker.postMessage({ type: 'load', id, data }) })
    return { version: v.version, rows: loaded.rows, buildMs: loaded.ms }
  })().catch(() => { ready = null; return null })
  return ready
}

export async function searchLocal(query) {
  const info = await loadIndex()
  if (!info || !worker) return null
  const id = ++seq
  return new Promise(res => { waiting.set(id, res); worker.postMessage({ type: 'search', id, query }) })
}

// instant results for the words typed, while the full search runs
export function useInstantResults(q, country, enabled) {
  const [s, setS] = useState(null)
  useEffect(() => {
    let live = true
    if (!enabled || !String(q || '').trim()) { setS(null); return undefined }
    searchLocal({ q, country: country || '', limit: 12 }).then(r => { if (live) setS(r && !r.error ? r : null) }).catch(() => { if (live) setS(null) })
    return () => { live = false }
  }, [q, country, enabled])
  return s
}
