// Guards: CF-247 s1999 Engine-ReaderImageBuildBinding (Platform Admin approval by name, 17 Dec 2026 23:13): a slot's running container is replaced before the next item or request when another build (or no recorded build) started it, never in the middle of one, so every result's reader_build names the image that read it; the image reports the hash of its own reader code on /health and the slot records it
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const W = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const S = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
const D = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')

test('s1999: the stale rule — running under another or no recorded build is stale; a stopped container or a matching build is not', () => {
  const src = W.slice(W.indexOf('export function staleContainer('), W.indexOf('export function pinnedBuild('))
  const staleContainer = new Function(src.replace('export function staleContainer(running: boolean, recordedBuild: string | null | undefined, wantBuild: string): boolean {', 'return function (running, recordedBuild, wantBuild) {'))()
  expect(staleContainer(true, 'c769bd8e2940', 'dc863dfc2a0b')).toBe(true)
  expect(staleContainer(true, null, 'dc863dfc2a0b')).toBe(true)
  expect(staleContainer(true, undefined, 'dc863dfc2a0b')).toBe(true)
  expect(staleContainer(true, 'dc863dfc2a0b', 'dc863dfc2a0b')).toBe(false)
  expect(staleContainer(false, 'c769bd8e2940', 'dc863dfc2a0b')).toBe(false)
})

test('s1999: replaced only at item and request boundaries; recorded at start; attested by the image', () => {
  // the check runs before the container is used for an item (alarm path) and for a single request (process path), not inside either
  expect(W).toContain("const bytes = await src.arrayBuffer();\n    await this.bindBuild();  // s1999: between items, never inside one\n    this.starting ??= this.ready(")
  expect(W).toContain("await this.bindBuild();  // s1999\n      this.starting ??= this.ready(idleMs)")
  expect(W.match(/await this\.bindBuild\(\)/g).length).toBe(2)
  expect(W).toContain('await c.destroy("reader build changed (s1999)")')
  expect(W).toContain("create table if not exists slot_build (k text primary key, build text not null, code text, at integer not null)")
  expect(W).toContain("want, String(h.code), Date.now()")  // s2008: recorded only after the image code is compared
  expect(W).toMatch(/const STOP_TRIES = \d+;\s+\/\/ fixed:/)
  expect(W).toContain('container: sb ? { build: sb.build, code: sb.code, started_at: sb.at } : null, worker_build:')
  expect(S).toContain('return out(200, { ok: true, method: PDF_METHOD, code: CODE_SHA })')
  expect(D).toContain('RUN cat server.ts reader/*.ts | sha256sum | cut -c1-16 > code.sha')
  // the result stamp is unchanged in meaning: it stays the Worker's build, now always the build that started the container
  expect(W).toContain('reader_build: String(this.env.READER_BUILD || "unknown") } }')
})
