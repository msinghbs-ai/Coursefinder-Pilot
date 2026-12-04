// Guards: CF-247 s1600 (Platform Admin 4 Dec 2026 10:51, item 0: the "fixed 2 minute" gaps of reader job be13cf0f were 20 refused result
// callbacks per La Trobe item, the jsonb store refusing a NUL character; results are cleaned, an unstorable item is recorded as failed, a lost
// item is reported, and a job may pin its reader build).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const G = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const C = fs.readFileSync('supabase/functions/ondemand-reader-callback/index.ts', 'utf8')

// the cleaning function, taken from the gateway source and run as written (types stripped)
function load(src, name) {
  const m = src.match(new RegExp(`export function ${name}\\(v: unknown\\): unknown \\{([\\s\\S]*?)\\n\\}`))
  expect(m, `${name} present`).toBeTruthy()
  const body = m[1].replace(/ as Record<string, unknown>/g, '').replace(/ as string/g, '')
  return new Function('v', `const cleanText = (x) => f(x); const f = (v) => {${body}}; return f(v)`)
}

test('a NUL and lone surrogates are removed from every string of a result; other text is unchanged', () => {
  for (const src of [G, C]) {
    const clean = load(src, 'cleanText')
    const res = { evidence_id: 'e', status: 'ok', output: { ok: true, status: 'read', passage: 'Learning mode \u0000On campus', list: ['a\u0000b', 'x\uD800y', 'ok 😀'] } }
    const out = clean(res)
    expect(out.output.passage).toBe('Learning mode On campus')
    expect(out.output.list).toEqual(['ab', 'xy', 'ok 😀'])
    expect(JSON.stringify(out)).not.toContain('\\u0000')
    expect(clean('Bachelor of Arts – Honours')).toBe('Bachelor of Arts – Honours')
  }
})

test('the gateway cleans each result before delivery and reports a lost item as failed', () => {
  expect(G).toContain('const res = cleanText(await this.readItem(m, it)')
  expect(G).toContain('error: "DELIVERY_LOST"')
  expect(G).toContain('const DELIVERY_TRIES = 20;')  // the delivery guard is unchanged
})

test('a job may pin its reader build: "<route>@<12 hex>" runs only on that build, otherwise BUILD_MISMATCH', () => {
  const m = G.match(/export function pinnedBuild\(readerVersion: unknown\): string \| null \{([\s\S]*?)\n\}/)
  const pinned = new Function('readerVersion', m[1])
  expect(pinned('fields-v1@f04bad379a1b')).toBe('f04bad379a1b')
  expect(pinned('description-v1')).toBeNull()
  expect(pinned(null)).toBeNull()
  expect(G).toContain('if (pin && pin !== String(this.env.READER_BUILD || "")) return refuse(409, "BUILD_MISMATCH", rid)')
})

test('the callback cleans results and records an item the store refuses (class 22) as failed, never a 20-try loop', () => {
  expect(C).toContain('v1.4.0 (s1600): results cleaned of NUL and lone surrogates')  // s1618 moved the callback to v1.5.0 (claims); the s1600 cleaning stays
  expect(C).toContain('cleanText(b.results || []) as any[]')
  expect(C).toContain('String(error.code || "").startsWith("22")')
  expect(C).toContain('error: "UNSTORABLE_OUTPUT"')
})
