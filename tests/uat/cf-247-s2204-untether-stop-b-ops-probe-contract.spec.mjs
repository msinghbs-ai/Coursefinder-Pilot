// Guards: CF-247 s2204 Untether-Cutover stop (b) (COORD-S1 release 260 §1, 26 Dec 2026 21:56 AEDT): the read-only /ops-v1 test mode of ondemand-reader-callback answers only the existing service caller, takes one stored PDF evidence id and refuses an address, writes nothing, never returns or logs the key, the signature or the signed answer, and is removed in the step 2 PR
import fs from 'node:fs'
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { buildSync } from 'esbuild'
import { test, expect } from '@playwright/test'

const DIR = 'supabase/functions/ondemand-reader-callback/'
const CB = fs.readFileSync(DIR + 'index.ts', 'utf8')
const P = fs.readFileSync(DIR + 'ops-probe.ts', 'utf8')
const V = fs.readFileSync(DIR + 'ops-verify.ts', 'utf8')
async function load(file) {
  const out = join(mkdtempSync(join(tmpdir(), 's2204-')), 'm.mjs')
  buildSync({ entryPoints: [file], bundle: true, format: 'esm', platform: 'neutral', outfile: out, logLevel: 'silent' })
  return import(out)
}

test('the caller\'s verifier gives the container contract\'s digest, fingerprint and verdict', async () => {
  const C = await load('cloudflare/reader-burst/container/ops/op-contract.ts'), M = await load(DIR + 'ops-verify.ts')
  const key = 'spec-only-key', rules = { field: 'aer', keys: {} }
  const req = { job_id: '11111111-2222-4333-8444-555555555555', item_id: '66666666-7777-4888-9999-000000000000', op: 'pdf_cell_grid', op_version: 1,
    evidence: { evidence_id: '66666666-7777-4888-9999-000000000000', sha256: 'a'.repeat(64), content_type: 'application/pdf', bytes_b64: 'JVBERg==' }, rules, rule_digest: await C.ruleDigest(rules) }
  expect(await M.ruleDigest(rules)).toBe(await C.ruleDigest(rules))
  expect(await M.requestFingerprint(req)).toBe(await C.requestFingerprint(req))
  const answer = await C.sign({ ok: false, op: req.op, op_version: 1, evidence_sha256: req.evidence.sha256, rule_digest: req.rule_digest, build: 'b'.repeat(16),
    request: { fingerprint: await C.requestFingerprint(req), job_id: req.job_id, item_id: req.item_id, evidence_id: req.evidence.evidence_id }, refusal: 'NO_MATCH' }, key)
  expect(await C.verifyFor(answer, req, key)).toEqual({ ok: true })
  expect(await M.verifyAnswer(answer, req, key)).toEqual({ ok: true, reason: null })
  expect((await M.verifyAnswer({ ...answer, build: 'c'.repeat(16) }, req, key)).reason).toBe('SIGNATURE')
  expect((await M.verifyAnswer(answer, req, 'another-key')).reason).toBe('SIGNATURE')
  expect((await M.verifyAnswer(answer, { ...req, item_id: 'x' }, key)).reason).toBe('REQUEST_MISMATCH')
  expect((await M.verifyAnswer({ ok: false, error: 'UNAUTHENTICATED' }, req, key)).reason).toBe('UNSIGNED')
  expect(V).toContain('const DOMAIN = "ss-reader-op-result-v1\\n";')
  expect(fs.readFileSync('cloudflare/reader-burst/container/ops/op-contract.ts', 'utf8')).toContain('const DOMAIN = "ss-reader-op-result-v1\\n";')
})

test('ops_probe is reached only on the one-time service path, before any dispatch', () => {
  const nonce = CB.indexOf('if (nonce) {'), probe = CB.indexOf('if (b.action === "ops_probe")'), dispatch = CB.indexOf('if (b.action !== "dispatch")')
  const callback = CB.indexOf('// a callback from the container')
  expect(CB.indexOf('svc_pilot_consume_nonce')).toBeLessThan(probe)
  expect(nonce).toBeGreaterThan(0)
  expect(probe).toBeGreaterThan(nonce)
  expect(probe).toBeLessThan(dispatch)
  expect(probe).toBeLessThan(callback)
  expect(CB.match(/ops_probe/g).length).toBe(2)  // the version note and the one branch
  expect(CB).toMatch(/const VERSION = "ondemand-reader-callback-v1\.5\.6";/)
})

test('one stored PDF evidence id: an address or any other field is refused, the bytes are checked', () => {
  expect(P).toContain('if (Object.values(body).some((v) => typeof v === "string" && v.includes("://"))) return { error: "ADDRESS_REFUSED" };')
  expect(P).toContain('if (Object.keys(body).some((k) => k !== "action" && k !== "evidence_id" && k !== "slot")) return { error: "UNKNOWN_FIELD" };')
  expect(P).toContain('c.rpc("svc_reader_job_items_v1", { p_evidence: [evidence_id] })')
  expect(P).toContain('c.storage.from("evidence").download(')
  expect(P).toContain('return done(409, { ok: false, error: "EVIDENCE_HASH_MISMATCH"')
  expect(P).toContain('if (!isPdf(bytes)) return done(415, { ok: false, error: "NOT_PDF"')
  // no catalogue value: the request carries no rule keys
  expect(P).toContain('const rules = { field: PROBE_FIELD, keys: {} };')
})

test('it writes nothing and leaks nothing: only the listed answer fields, no log line', () => {
  expect(P).not.toMatch(/console\./)
  expect(P).not.toMatch(/\.(insert|upsert|update|delete|upload|remove)\(/)
  expect((P.match(/c\.rpc\(/g) || []).length).toBe(1)
  expect(P).toContain('return { ok: a.ok, error: a.error, evidence_id: a.evidence_id, slot: a.slot, pdf_bytes: a.pdf_bytes, http: a.http, build: a.build,')
  expect(P).toContain('    verified: a.verified, reason: a.reason, ms: a.ms, workerVersion };')
  expect(P).toContain('const done = (status: number, a: ProbeResult) => ({ status, body: probeAnswer(a, version) });')
  expect(P).toContain('const v = await verifyAnswer(answer, req, key);')
  expect(V).not.toMatch(/console\./)
  for (const leak of ['signature: ', 'answer: answer', 'result:', 'console', 'detail:']) expect(P.split('function opsProbe')[1]).not.toContain(leak)
})

test('the mode is marked for removal in the step 2 PR', () => {
  expect(P).toContain('Removed in the Untether-Cutover step 2 PR, which replaces it with the dispatcher (release 260 §1, last condition).')
  expect(CB).toContain('removed in the Untether-Cutover step 2 PR')
})
