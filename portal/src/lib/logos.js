import { useEffect, useState } from 'react'
import { supabase } from './supabase.js'

// s1527 (S1 consolidated prompt, Step 1.1): every provider tile shows the provider's own logo from the logo store
// (catalogue.provider_assets, private bucket provider-assets). The edge function provider-asset-access signs each file for 30 minutes;
// ids asked for in the same moment go in one request (at most 100), and an answer is kept until shortly before it expires.
// A provider with no logo, or an image that fails, keeps the two-letter tile (ProviderLogo).
const BATCH = 100  // fixed: the edge function's own most ids per request
const SAFETY_MS = 120000  // fixed: ask again two minutes before a signed address expires
const cache = new Map()  // key -> { url, exp } ; url null = no logo held
const waiting = new Map()  // key -> [resolve]
let timer = null

const keyFor = ({ courseId, providerId }) => (providerId ? `p:${providerId}` : courseId ? `c:${courseId}` : '')

async function flush() {
  timer = null
  const keys = [...waiting.keys()]
  for (let i = 0; i < keys.length; i += BATCH) {
    const part = keys.slice(i, i + BATCH)
    const course_ids = part.filter(k => k.startsWith('c:')).map(k => k.slice(2))
    const provider_ids = part.filter(k => k.startsWith('p:')).map(k => k.slice(2))
    let items = [], ttl = 1800
    try {
      const { data, error } = await supabase.functions.invoke('provider-asset-access', { body: { course_ids, provider_ids } })
      if (!error && Array.isArray(data?.items)) { items = data.items; ttl = Number(data.expires_in) || ttl }
    } catch { /* the tiles keep their initials */ }
    const exp = Date.now() + ttl * 1000 - SAFETY_MS
    const got = new Map()
    for (const it of items) {
      if (it.course_id) got.set(`c:${it.course_id}`, it.url || null)
      if (it.provider_id && !it.course_id) got.set(`p:${it.provider_id}`, it.url || null)
    }
    for (const k of part) {
      const url = got.has(k) ? got.get(k) : null
      cache.set(k, { url, exp })
      for (const done of waiting.get(k) || []) done(url)
      waiting.delete(k)
    }
  }
}

export function logoFor(ref) {
  const k = keyFor(ref)
  if (!k) return Promise.resolve(null)
  const hit = cache.get(k)
  if (hit && hit.exp > Date.now()) return Promise.resolve(hit.url)
  return new Promise(resolve => {
    waiting.set(k, [...(waiting.get(k) || []), resolve])
    if (!timer) timer = setTimeout(flush, 30)  // fixed: gather the tiles drawn in the same moment
  })
}

export function useProviderLogo(ref) {
  const k = keyFor(ref)
  const hit = k ? cache.get(k) : null
  const [url, setUrl] = useState(hit && hit.exp > Date.now() ? hit.url : undefined)
  useEffect(() => {
    let live = true
    if (!k) { setUrl(null); return undefined }
    logoFor(ref).then(u => { if (live) setUrl(u) })
    return () => { live = false }
  }, [k]) // eslint-disable-line react-hooks/exhaustive-deps
  return url
}
