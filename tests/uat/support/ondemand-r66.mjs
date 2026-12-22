// Guards: release 69 §8, s2080. Run the actual POST handler offline with a deterministic RPC boundary.
// This adapter never loads the Deno client or process environment. No network, credential or database access.
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'
import { runInNewContext } from 'node:vm'
import assert from 'node:assert/strict'

const file = 'supabase/functions/ondemand-run/index.ts'
export async function invoke(body, reply, { lane = 'lane_a', anonymous = false, invalid = false } = {}) {
  const source = readFileSync(file, 'utf8').replace(/^import .*$/gm, '')
  const calls = []
  const rpc = async (name, params) => {
    if (name === 'api_key_auth_v1') {
      const { p_platform, p_version } = params
      calls.push({ name, p_platform, p_version })
      return { data: invalid ? null : { key_name: lane } }
    }
    calls.push({ name, ...structuredClone(params) })
    if (name === 'api_request_log_v1') return { data: null }
    assert.equal(name, 'ondemand_api_v1')
    return structuredClone(reply)
  }
  let handle
  const Deno = { env: { get: () => 'offline' }, serve(fn) { handle = fn } }
  runInNewContext(stripTypeScriptTypes(source), {
    Deno, createClient: () => ({ rpc }), Response, TextEncoder, crypto, performance
  }, { filename: file, timeout: 1000 })
  const res = await handle(new Request('https://example.invalid/functions/v1/ondemand-run', {
    method: 'POST', headers: anonymous ? {} : { authorization: 'Bearer synthetic-test-marker' },
    body: JSON.stringify(body)
  }))
  const json = await res.json()
  const logs = calls.filter(c => c.name === 'api_request_log_v1')
  assert.equal(logs.length, 1)
  const [log] = logs
  assert.equal(log.p_status, res.status)
  assert.equal(log.p_request_id, res.headers.get('x-request-id'))
  assert.equal(log.p_platform, 'ondemand')
  assert.equal(log.p_version, 'v1')
  assert.equal(log.p_key_name, anonymous || invalid ? null : lane)
  assert.equal(json.api_version, 'ondemand-v1')
  assert.equal(res.headers.get('cache-control'), 'no-store')
  assert.doesNotMatch(JSON.stringify([json, calls]), /synthetic-test-marker/)
  const auth = calls.filter(c => c.name === 'api_key_auth_v1')
  assert.deepEqual(auth, anonymous ? [] : [{ name: 'api_key_auth_v1', p_platform: 'ondemand', p_version: 'v1' }])
  const actions = calls.filter(c => c.name === 'ondemand_api_v1')
  if (anonymous || invalid) assert.deepEqual(actions, [])
  else {
    assert.equal(log.p_action, body.action)
    assert.equal(actions.length, 1)
    assert.equal(actions[0].p_key_name, lane)
    assert.equal(actions[0].p_action, body.action)
  }
  return { status: res.status, json, actions }
}

export async function readStatus(record) {
  const body = { action: 'status', request: record.request }
  const { status, json, actions } = await invoke(body, { data: record })
  assert.equal(status, 200)
  assert.deepEqual(actions[0].p_body, { request: record.request })
  assert.equal(json.request, record.request)
  return json
}
