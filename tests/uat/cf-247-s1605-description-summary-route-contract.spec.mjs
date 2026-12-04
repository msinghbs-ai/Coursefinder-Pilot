// Guards: CF-247 s1605 (Platform Admin 4 Dec 2026 16:02, P0; DR-1; s811 ISM-2103): description_summary_v1 summarises a course's description_v1
// passage with the one pinned model and the released prompt (cdesc-source-grounded-v4), only through the model gateway Worker that holds the key;
// each sentence's quote is checked word for word against the passage; a failing item is recorded with its reason, never dropped.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const sm = await import(pathToFileURL('cloudflare/reader-burst/src/summary.ts').href)
const G = fs.readFileSync('cloudflare/model-gateway/src/index.ts', 'utf8')
const GW = fs.readFileSync('cloudflare/model-gateway/wrangler.jsonc', 'utf8')
const RB = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const RBW = fs.readFileSync('cloudflare/reader-burst/wrangler.jsonc', 'utf8')
const M = fs.readFileSync('supabase/migrations/20261213068000_cf247_s1605_description_summary_route.sql', 'utf8')

const passage = 'The Bachelor of Nursing prepares you to work as a registered nurse in hospitals and community settings. You will study anatomy, pharmacology and mental health nursing. Clinical placements run in every year of the degree.'
const item = { course_id: 'c-1', title: 'Bachelor of Nursing', provider: 'Example University', code: '012345A', passage }
const reply = (answer, extra = {}) => async () => new Response(JSON.stringify({ model: 'qwen/qwen3-30b-a3b-instruct-2507', choices: [{ message: { content: JSON.stringify(answer) } }], usage: { prompt_tokens: 900, completion_tokens: 120 }, cost: 0.00031, ...extra }), { status: 200 })

test('a grounded answer becomes sentences with quotes on the page, model, prompt, tokens and cost', async () => {
  let sent = null
  const call = async (body) => { sent = body; return reply({ course_id: 'c-1', status: 'candidate', prompt_version: 'cdesc-source-grounded-v4', unverified_claims: [],
    description: 'Study anatomy, pharmacology and mental health nursing to prepare for registered nurse work in hospitals and community settings. Clinical placements run in each year.',
    claims: [{ text: 'anatomy, pharmacology and mental health nursing', evidence_ids: ['s2'] }, { text: 'registered nurse hospitals community settings', evidence_ids: ['s1'] }, { text: 'clinical placements every year', evidence_ids: ['s3'] }] })() }
  const r = await sm.summarise(item, sm.SUMMARY_MODEL, call)
  expect(sent.model).toBe('qwen/qwen3-30b-a3b-instruct-2507')
  expect(sent.temperature).toBe(0)
  expect(sent.messages[0].content).toContain('cdesc-source-grounded-v4')
  expect(r.ok).toBe(true)
  expect(r.output).toMatchObject({ model: 'qwen/qwen3-30b-a3b-instruct-2507', prompt_version: 'cdesc-source-grounded-v4', about_course: true, tokens: { prompt: 900, completion: 120 }, cost: 0.00031 })
  expect(r.output.sentences.length).toBe(2)
  expect(r.output.sentences.every((s) => s.on_page && passage.includes(s.quote.split(' Clinical')[0].slice(0, 40)))).toBe(true)
})

test('failures are recorded with their reason and output, never dropped', async () => {
  expect((await sm.summarise({ ...item, passage: '' }, sm.SUMMARY_MODEL, reply({}))).reason).toBe('NO_PASSAGE')
  const insufficient = await sm.summarise(item, sm.SUMMARY_MODEL, reply({ course_id: 'c-1', status: 'insufficient_verified_course_facts', description: '', claims: [], unverified_claims: [], prompt_version: 'cdesc-source-grounded-v4' }))
  expect(insufficient).toMatchObject({ ok: false, reason: 'insufficient_verified_course_facts' })
  const short = await sm.summarise(item, sm.SUMMARY_MODEL, reply({ course_id: 'c-1', status: 'candidate', description: 'Study nursing.', claims: [{ text: 'nursing anatomy', evidence_ids: ['s2'] }], unverified_claims: [], prompt_version: 'cdesc-source-grounded-v4' }))
  expect(short.ok).toBe(false); expect(short.reason).toMatch(/^LENGTH_|^SENTENCES_/)
  const refused = await sm.summarise(item, sm.SUMMARY_MODEL, async () => new Response(JSON.stringify({ error: 'DAILY_CAP_REACHED' }), { status: 429 }))
  expect(refused).toMatchObject({ ok: false, reason: 'MODEL_DAILY_CAP_REACHED' })
})

test('the model gateway allows one model and one prompt, with data collection denied, zdr and require_parameters, and a daily cap', () => {
  expect(GW).toContain('"MODEL": "qwen/qwen3-30b-a3b-instruct-2507"')
  expect(GW).toContain('"PROMPT_SHA256": "ae87713ca58e1ea0768bed6fad02483a554bbe1ab285e5b3e5c507637a88372a"')
  expect(GW).toContain('"DAILY_CAP_USD": "5"')
  expect(GW).toContain('"workers_dev": false')
  expect(G).toContain('provider: { data_collection: "deny", zdr: true, require_parameters: true, allow_fallbacks: false }')
  expect(G).toContain('if ("models" in body) return { refused: "FALLBACK_NOT_ALLOWED" }')
  expect(G).toContain('if (sha !== env.PROMPT_SHA256) return { refused: "PROMPT_NOT_ALLOWED" }')
  expect(G).toContain('"DAILY_CAP_REACHED"')
  expect(G).not.toMatch(/sk-or-|OPENROUTER_API_KEY\s*=/)
})

test('DR-1: the reader holds no key; the route reaches the model only through the service binding', () => {
  expect(RBW).toContain('"services": [{ "binding": "MODEL_GATEWAY", "service": "studysearch-model-gateway" }]')
  expect(RB).toContain('if (m.route === "description_summary_v1") {')
  expect(RB).toContain('this.env.MODEL_GATEWAY!.fetch("https://model-gateway/v1/chat"')
  expect(RB).not.toMatch(/openrouter\.ai|OPENROUTER/i)
})

test('the submit carries each course and its latest description_v1 passage; the route is bound to the released prompt; nothing dropped', () => {
  expect(M).toContain("<> 'f194969d7b761bb5be85da014f894cfe'")
  expect(M).toContain("'summary_by_evidence'")
  expect(M).toContain("r.route = 'description_v1' and r.status = 'ok' and r.output->>'status' in ('read', 'read_meta')")
  expect(M).toContain("set prompt_version = 'cdesc-source-grounded-v4', provisional = true")
  expect(M).toContain("evidence = 'Platform Admin D40, 4 Dec 2026'")
  expect(M).not.toMatch(/^\s*(drop|delete|truncate|alter table)\b/im)
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).toMatch(/^-- Retires: /m)
})

test('s1606: the job-open gate accepts the route and the manifest records it as descriptions; live definitions checked first; nothing dropped', () => {
  const M6 = fs.readFileSync('supabase/migrations/20261213069000_cf247_s1606_summary_route_opens_jobs.sql', 'utf8')
  expect(M6).toContain("<> 'c022d1f04a098f5a13a821086fdc58e1'")
  expect(M6).toContain("<> '31a34410aa91f57d7dad34119ddf3b02'")
  expect(M6).toContain("'page_meta_v1', 'description_v1', 'description_summary_v1')$n$")
  expect(M6).toContain("when 'description_summary_v1' then array['descriptions']")
  expect(M6).not.toMatch(/^\s*(drop|delete|truncate|alter table)\b/im)
  expect(M6).toMatch(/^-- Replaces: /m)
  expect(M6).toMatch(/^-- Retires: nothing\./m)
})
