// Guards: CF-247 s1640 (COORD-20261205-121 (2)): a reader job keeps its claim alive while its items run (a heartbeat every 30 s, a renewed claim adopted, a platform stop honoured after the item in hand), so a job longer than the claim lease is not stopped STALE_CLAIM; a model call is abandoned after 60 s as MODEL_TIMEOUT, and an unreadable model answer is asked for once more with every attempt's tokens and cost kept
// CF-247 s1640. cloudflare/reader-burst/src/keepalive.ts, cloudflare/reader-burst/src/index.ts, cloudflare/reader-burst/src/summary.ts
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const ka = await import(pathToFileURL('cloudflare/reader-burst/src/keepalive.ts').href)
const sm = await import(pathToFileURL('cloudflare/reader-burst/src/summary.ts').href)
const RB = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

const passage = 'The Bachelor of Nursing prepares you to work as a registered nurse in hospitals and community settings. You will study anatomy, pharmacology and mental health nursing. Clinical placements run in every year of the degree.'
const item = { course_id: 'c-1', title: 'Bachelor of Nursing', provider: 'Example University', code: '012345A', passage }
const good = { course_id: 'c-1', status: 'candidate', prompt_version: 'cdesc-source-grounded-v4', unverified_claims: [],
  description: 'Study anatomy, pharmacology and mental health nursing to prepare for registered nurse work in hospitals and community settings. Clinical placements run in each year.',
  claims: [{ text: 'anatomy, pharmacology and mental health nursing', evidence_ids: ['s2'] }, { text: 'registered nurse hospitals community settings', evidence_ids: ['s1'] }, { text: 'clinical placements every year', evidence_ids: ['s3'] }] }
const answer = (content, finish = 'stop') => new Response(JSON.stringify({ model: 'qwen/qwen3-30b-a3b-instruct-2507', choices: [{ message: { content }, finish_reason: finish }], usage: { prompt_tokens: 900, completion_tokens: 3 }, cost: 0.0002 }), { status: 200 })

test('fixture: a job longer than the lease keeps beating while one slow item runs, and adopts the renewed claim', async () => {
  const seen = []; let claim = { claim_id: 'a', generation: 1 }
  const k = ka.startKeepAlive(async () => ({ ok: true, current: { claim_id: 'a', generation: 2 } }), (a) => { seen.push(a); claim = a.current }, 20)
  await sleep(170)                       // one item far longer than the beat interval (stands in for 191 s against a 120 s lease)
  const t = Date.now(); await k.end(); const endMs = Date.now() - t
  expect(k.beats()).toBeGreaterThanOrEqual(5)
  expect(claim.generation).toBe(2)
  expect(k.stopRequested()).toBe(false)
  expect(endMs).toBeLessThan(50)       // ending wakes the sleeping beat at once; no timer is left behind
  const n = k.beats(); await sleep(60); expect(k.beats()).toBe(n)
})

test('a stop answered by a heartbeat is reported; a lost heartbeat is tolerated', async () => {
  let i = 0
  const k = ka.startKeepAlive(async () => { i++; if (i === 1) throw new Error('lost'); return i >= 3 ? { stop: true } : { ok: true } }, () => {}, 15)
  await sleep(120); await k.end()
  expect(k.stopRequested()).toBe(true)
  expect(i).toBe(3)
  expect(ka.HEARTBEAT_EVERY_MS).toBe(30000)
})

test('an unreadable answer is asked for once more; tokens and cost of both attempts are kept', async () => {
  let calls = 0
  const r = await sm.summarise(item, sm.SUMMARY_MODEL, async () => (++calls === 1 ? answer('{"cour') : answer(JSON.stringify(good))))
  expect(calls).toBe(2)
  expect(r.ok).toBe(true)
  expect(r.output).toMatchObject({ attempts: 2, tokens: { prompt: 1800, completion: 6 } })
  expect(r.output.cost).toBeCloseTo(0.0004, 6)
})

test('two unreadable answers: UNREADABLE_ANSWER with attempts, finish reason and length; a timeout is not retried', async () => {
  let calls = 0
  const u = await sm.summarise(item, sm.SUMMARY_MODEL, async () => { calls++; return answer('{', 'length') })
  expect(calls).toBe(2)
  expect(u).toMatchObject({ ok: false, reason: 'UNREADABLE_ANSWER', output: { attempts: 2, finish_reason: 'length', content_chars: 1 } })
  calls = 0
  const t = await sm.summarise(item, sm.SUMMARY_MODEL, async () => { calls++; return new Response(JSON.stringify({ error: 'TIMEOUT' }), { status: 504 }) })
  expect(calls).toBe(1)
  expect(t).toMatchObject({ ok: false, reason: 'MODEL_TIMEOUT', output: { attempts: 1 } })
})

test('the Durable Object: model calls carry a 60 s time-out; the keep-alive runs around the items and its stop finishes the job', () => {
  expect(RB).toContain('const MODEL_TIMEOUT_MS = 60000;  // fixed: an API time-out (G2 keeps these in code)')
  expect(RB).toContain('signal: AbortSignal.timeout(MODEL_TIMEOUT_MS) })')
  expect(RB).toContain('.catch((e) => new Response(JSON.stringify({ error: (e as Error)?.name === "TimeoutError" ? "TIMEOUT" : "UNREACHABLE" }), { status: 504 })), page);')
  const k = RB.indexOf('const ka = startKeepAlive('), loop = RB.indexOf('for (const d of due) {'), end = RB.indexOf('} finally { await ka.end() }')
  expect(k).toBeGreaterThan(0); expect(loop).toBeGreaterThan(k); expect(end).toBeGreaterThan(loop)
  expect(RB).toContain('if (ka.stopRequested()) break;')
  expect(RB).toMatch(/if \(ka\.stopRequested\(\)\) \{[^}]*update jobs set state = 'stopped'[\s\S]{0,200}callback\("finish", j\.id, \{ ok: false/)
  expect(RB).toContain('let claim = claimOf(m.claim);')
})
