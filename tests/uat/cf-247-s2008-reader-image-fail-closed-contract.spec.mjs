// Guards: CF-247 s2008 Engine-ReaderGateMaintenance MAINT-05 (Platform Admin approval admin PR 3498; PC-V743-AU53-03 hold): the reader container is served only when its own image code equals the expected code the deploy built (unset, unknown or different refuses); a container that does not stop keeps its record and nothing is read on it; a running container with no record for this build is never adopted; container results name the slot's recorded build and code; a job resumed after a deploy is stopped (BUILD_MISMATCH) before any item is read
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'

const W = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const Y = fs.readFileSync('.github/workflows/cloudflare-reader-deploy.yml', 'utf8')
const load = (from, to, name) => new Function(transformSync(W.slice(W.indexOf(from), W.indexOf(to)).replace(/export function/g, 'function'), { loader: 'ts' }).code + `\nreturn ${name}`)()

test('s2008: the image code is compared, fail closed', () => {
  const imageMatches = load('export function imageMatches(', '// s2008: a job resumed', 'imageMatches')
  expect(imageMatches('0123456789abcdef', '0123456789abcdef')).toBe(true)
  expect(imageMatches('0123456789abcdef', 'fedcba9876543210')).toBe(false)
  expect(imageMatches(undefined, '0123456789abcdef')).toBe(false)
  expect(imageMatches('unknown', 'unknown')).toBe(false)
  expect(imageMatches('', '')).toBe(false)
})

test('s2008: a resumed job runs only on the build it started under or pins', () => {
  const resumeAllowed = load('export function resumeAllowed(', 'async function hmac(', 'resumeAllowed')
  expect(resumeAllowed({ started_build: 'ac30cc2eddfd' }, 'ac30cc2eddfd')).toBe(true)
  expect(resumeAllowed({ started_build: 'ac30cc2eddfd' }, 'b1b2b3b4b5b6')).toBe(false)
  expect(resumeAllowed({ reader_version: 'fields-v1@ac30cc2eddfd' }, 'ac30cc2eddfd')).toBe(true)
  expect(resumeAllowed({ reader_version: 'fields-v1@ac30cc2eddfd', started_build: 'ac30cc2eddfd' }, 'b1b2b3b4b5b6')).toBe(false)
  expect(resumeAllowed({ reader_version: 'fields-v1' }, 'ac30cc2eddfd')).toBe(false)  // started before the binding existed: stopped, re-dispatched
})

test('s2008: wiring — no adoption, no record deleted while running, container ident, resume check, deploy passes the expected code', () => {
  expect(W).toContain('if (c.running) throw new Error("CONTAINER_NOT_REPLACED");\n    this.ctx.storage.sql.exec("delete from slot_build where k = \'container\'");')
  expect(W).toContain('if (!sb || sb.build !== want) throw new Error("CONTAINER_BUILD_UNBOUND");')
  expect(W).toContain('if (!imageMatches(this.env.READER_CODE, sb.code)) throw new Error("IMAGE_CODE_MISMATCH");')
  expect(W).toContain('if (!imageMatches(this.env.READER_CODE, h?.code)) {')
  expect(W).not.toContain('if (fresh || this.recordedBuild() === null)')
  expect(W).toContain('wall_ms: Date.now() - t0, ...this.containerIdent(it) };')
  expect(W).toContain('reader_build: this.containerIdent(it).reader_build } } } : {}),')
  expect(W).toContain('m.started_build = String(this.env.READER_BUILD || "");')
  expect(W).toContain('if (!resumeAllowed(m, String(this.env.READER_BUILD || ""))) {')
  expect(W.indexOf('if (!resumeAllowed(m,')).toBeLessThan(W.indexOf('const hb = await this.callback("heartbeat"'))
  expect(Y).toContain('--var "READER_BUILD:${GITHUB_SHA:0:12}" --var "READER_CODE:$rcode"')
  expect(Y).toContain("rcode=$(docker run --rm --platform linux/amd64 --entrypoint cat ss-reader-verify /app/code.sha")
})
