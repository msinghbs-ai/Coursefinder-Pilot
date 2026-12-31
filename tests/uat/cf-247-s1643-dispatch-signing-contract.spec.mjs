// Guards: CF-247 s1643 (COORD-20261205-147 (2)): a reader dispatch signs every item's object in batches (one retry each) before the job opens, so a signing failure never drops an item silently and never leaves an opened job without a worker; an item still unsigned is logged and counted, and a dispatch with no signed item opens nothing
// CF-247 s1643. supabase/functions/ondemand-reader-callback/sign.ts, index.ts v1.5.2
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const sg = await import(pathToFileURL('supabase/functions/ondemand-reader-callback/sign.ts').href)
const E = fs.readFileSync('supabase/functions/ondemand-reader-callback/index.ts', 'utf8')

const store = ({ batchFails = new Set(), oneFails = new Set(), batchError = false } = {}) => {
  const calls = { batch: 0, one: 0, sizes: [] }
  return { calls, s: {
    async createSignedUrls(paths) { calls.batch++; calls.sizes.push(paths.length); if (batchError) throw new Error('down')
      return { data: paths.map((p) => batchFails.has(p) ? { path: p, signedUrl: null, error: 'x' } : { path: p, signedUrl: 'u:' + p, error: null }), error: null } },
    async createSignedUrl(p) { calls.one++; return oneFails.has(p) ? { data: null, error: 'x' } : { data: { signedUrl: 'r:' + p }, error: null } } } }
}

test('all paths signed in batches of 200, each path once', async () => {
  const paths = Array.from({ length: 450 }, (_, i) => 'p' + i).concat(['p1', 'p2'])
  const { s, calls } = store()
  const m = await sg.signAll(s, paths, 60)
  expect(m.size).toBe(450)
  expect(calls.sizes).toEqual([200, 200, 50])
  expect(calls.one).toBe(0)
})

test('a path the batch did not sign is retried once; one that still fails is left out (to be logged and counted)', async () => {
  const { s, calls } = store({ batchFails: new Set(['a', 'b']), oneFails: new Set(['b']) })
  const m = await sg.signAll(s, ['a', 'b', 'c'], 60)
  expect(m.get('a')).toBe('r:a'); expect(m.get('c')).toBe('u:c'); expect(m.has('b')).toBe(false)
  expect(calls.one).toBe(2)
})

test('a failed batch call falls back to one retry per path', async () => {
  const { s, calls } = store({ batchError: true })
  const m = await sg.signAll(s, ['a', 'b'], 60)
  expect(m.size).toBe(2); expect(calls.one).toBe(2)
})

test('the dispatch signs before it opens, refuses SIGN_FAILED with nothing signed, logs and counts unsigned items, and has no silent drop', () => {
  expect(E).toMatch(/const VERSION = "ondemand-reader-callback-v1\.(?:5\.(?:[2-9]|[1-9]\d+)|(?:[6-9]|[1-9]\d+)\.\d+)";/)
  expect(E).toContain('import { signAll, type SignStore } from "./sign.ts";')
  const sign = E.indexOf('const urls = await signAll('), open = E.indexOf('c.rpc("svc_reader_job_open_v2"')
  expect(sign).toBeGreaterThan(0); expect(open).toBeGreaterThan(sign)
  expect(E).toContain('return j({ ok: false, refused: "SIGN_FAILED", workerVersion: VERSION }, 200);')
  expect(E).toContain('if (unsigned.length) console.error(JSON.stringify({ at: "SIGN", job: g.job_id, unsigned: unsigned.length, evidence: unsigned.slice(0, 50) }));')
  expect(E).toContain('items: signed.length, unsigned: unsigned.length, gateway: r.status')
  expect(E).not.toMatch(/createSignedUrl\(String\(it\.storage_path\)[^\n]*\n\s*if \(s\.error \|\| !s\.data\?\.signedUrl\) continue;/)
})
