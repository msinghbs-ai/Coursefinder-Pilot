// Guards: releases 257 §2 and 264 §2, s2201 and s2209. A held fee list's on-demand dry run must bind the exact PDF read to its preview without applying fees.
import { test } from '@playwright/test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createHash, webcrypto } from 'node:crypto'
import { stripTypeScriptTypes } from 'node:module'
import { runInNewContext } from 'node:vm'

// Exercise the actual request handler and row parser. Only the PDF decoder, network,
// Deno runtime and service boundaries are substitutes. No imports or environment from Deno.
const file = 'supabase/functions/fee-schedule-etl/index.ts'
const source = stripTypeScriptTypes(readFileSync(file, 'utf8')
  .replace(/^import .*$/gm, '').replace(/^export /gm, ''))
const url = 'https://provider.invalid/fees.pdf'
const evidence = '00000000-0000-4000-8000-000000000017'
const registration = { provider_cricos: '00000A', fee_year: 2027, basis: 'annual', label: 'Fixture', url, codes: ['000001A'], held: true }

async function preview(refused, reusedPath = null) {
  const pdf = Buffer.from('%PDF-1.7\n' + (refused ? 'fallback' : 'direct') + '\n%%EOF')
  const sha = createHash('sha256').update(pdf).digest('hex')
  const uploads = [], captures = [], records = [], reads = [], unexpected = []
  const client = {
    storage: { from(bucket) { return { async upload(path, bytes) {
      uploads.push({ bucket, path, bytes: Buffer.from(bytes) })
      return { data: { path }, error: null }
    } } } },
    async rpc(name, args) {
      switch (name) {
        case 'svc_pilot_consume_nonce':
        case 'svc_provider_url_own_v1':
        case 'svc_fc_spend': return { data: true }
        case 'svc_fee_schedule_registrations_v2': return { data: args.p_include_held ? { fixture: registration } : {} }
        case 'svc_reader_rule_v1': return { data: { value: ({
          schedule_routes: ['direct', 'firecrawl'], schedule_amount_cell_patterns: ['^[$][0-9,]+$'], schedule_amount_range: [1, 99999]
        })[args.p_key] ?? [] } }
        case 'svc_coverage_firecrawl': return { data: { secret: 'offline' } }
        case 'svc_fee_schedule_rules_digest_v1': return { data: 'offline' }
        case 'svc_fee_schedule_preview': return { data: { conflicts: [], bound: args.p_rows.length } }
        case 'svc_fee_schedule_capture_v1':
          captures.push(structuredClone(args))
          if (reusedPath) return { data: { evidence_id: evidence, new: false, storage_path: reusedPath } }
          return { data: { evidence_id: evidence, new: true } }
        case 'svc_fee_schedule_dry_run_record_v1':
          records.push(structuredClone(args))
          return { data: { recorded: true, codes_match: true } }
        default: unexpected.push(name); throw Error('Unexpected RPC ' + name)
      }
    }
  }
  let handle
  runInNewContext(source, {
    createClient: () => client, Deno: { env: { get: () => 'offline' }, serve(fn) { handle = fn } },
    crypto: webcrypto, URL, Response, TextEncoder, TextDecoder, atob, AbortSignal,
    async fetch(input) {
      if (String(input) === new URL('/robots.txt', url).href) return new Response('')
      assert.equal(String(input), url)
      reads.push('direct')
      return refused ? new Response('refused', { status: 403 }) : new Response(pdf)
    },
    fcClient: () => ({ async scrape() {
      reads.push('firecrawl')
      return { accepted: true, raw_base64: pdf.toString('base64') }
    } }),
    async getDocumentProxy(bytes) {
      assert.deepEqual(Buffer.from(bytes), pdf)
      const items = ['Fixture Degree', '000001A', '$12,000'].map((str, x) => ({ str, transform: [1, 0, 0, 1, x, 10] }))
      return { numPages: 1, getPage: async () => ({ getTextContent: async () => ({ items }) }) }
    }
  }, { filename: file, timeout: 1000 })
  const response = await handle(new Request('https://fixture.invalid/', {
    method: 'POST', headers: { 'x-cf-run-nonce': 'fixture' },
    body: JSON.stringify({ mode: 'dry_run', schedule: 'fixture', provider_id: '00000000-0000-4000-8000-000000000018' })
  }))
  const body = await response.json()
  assert.deepEqual(unexpected, [])
  assert.equal(body.ok, true, JSON.stringify(body))
  assert.equal(body.held, true)
  assert.equal(body.parsedRows, 1)
  assert.deepEqual(reads, refused ? ['direct', 'firecrawl'] : ['direct'])
  assert.equal(records.length, 1)
  assert.equal(records[0].p_sha256, sha)
  assert.equal(records[0].p_evidence, evidence, 'The dry-run record must reference the evidence returned for the bytes parsed')
  assert.deepEqual(records[0].p_codes, registration.codes)
  assert.equal(records[0].p_result.parsed_rows, 1)
  assert.equal(captures.length, 1)
  assert.equal(captures[0].p_url, url)
  assert.equal(captures[0].p_sha256, sha)
  assert.equal(captures[0].p_mime, 'application/pdf')
  assert.equal(captures[0].p_schedule, 'fixture')
  if (reusedPath) {
    assert.notEqual(captures[0].p_storage_path, reusedPath, 'The upload and the older evidence must have distinct paths')
    const identity = ref => [ref.evidence_id, ref.new, ref.storage_path]
    assert.deepEqual(
      [identity(body.dry_run_evidence), identity(records[0].p_result.store)],
      [[evidence, false, reusedPath], [evidence, false, reusedPath]],
      'The reply and saved preview must both name the object belonging to the reused evidence ID'
    )
  }
  assert.deepEqual(uploads, [{ bucket: 'evidence', path: captures[0].p_storage_path, bytes: pdf }])
}

test('a held PDF dry run records the direct response as evidence without another read', async () => preview(false))
test('after a direct 403 the held dry run records the fallback PDF, never the refusal body', async () => preview(true))
test('a dry run reusing identical bytes cites the existing evidence path in both the reply and the saved preview', async () => {
  await preview(false, 'fixture/older-copy.pdf')
})
