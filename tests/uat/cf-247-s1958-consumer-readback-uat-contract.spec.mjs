// Guards: Engine-ConsumerReadbackUAT (Platform Admin by name, 15 Dec 2026 05:40 AEDT): read-only consumer verification of Website v3 and Zoho v3 for nominated course codes, with dedicated s935 UAT keys; credentials never exposed; no consumer write permission and no API contract change.
// CF-247 s1958. .github/workflows/consumer-readback-uat.yml and scripts/ci/consumer-readback-uat.py.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const W = fs.readFileSync('.github/workflows/consumer-readback-uat.yml', 'utf8')
const S = fs.readFileSync('scripts/ci/consumer-readback-uat.py', 'utf8')

test('hand-started only, read-only repository permission, the project confirmed', () => {
  expect(W).toMatch(/^on:\n  workflow_dispatch:/m)
  expect(W).not.toMatch(/^\s+(push|pull_request|schedule):/m)
  expect(W).toMatch(/^permissions:\n  contents: read$/m)
  expect(W).toContain('if [ "$CONFIRM" != "$REF" ]; then')
  expect(W).toContain('python3 -I scripts/ci/consumer-readback-uat.py')
})

test('nominated codes only, the read-only course action only, both v3 consumers', () => {
  expect(S).toContain("re.fullmatch(r'[0-9]{6}[0-9A-Z]', c)")
  expect(S).toContain('len(codes) > MAX_CODES')
  expect(S).toContain("{'action': 'course', 'course_code': code}")
  expect(S).toContain("{'action': 'course', 'cricos_course_code': code}")
  const actions = [...S.matchAll(/'action': '([a-z_]+)'/g)].map((m) => m[1])
  expect(new Set(actions)).toEqual(new Set(['course']))
  expect(S).toContain("f'{FN}/{platform}-api-v3'")
})

test('dedicated s935 keys: a token made per run, only its hash stored, switched off at the end, never printed', () => {
  expect(S).toContain("KEYS = {'website': 'uat_readback_website_v3', 'zoho': 'uat_readback_zoho_v3'}")
  expect(S).toContain('secrets.token_hex(32)')
  expect(S).toContain('hashlib.sha256(tokens[p].encode()).hexdigest()')
  expect(S).toMatch(/finally:\n\s+for p, name in KEYS\.items\(\):\n\s+try:\n\s+q\(f"update private\.api_keys set enabled = false/)
  expect(S).toContain('tokens.clear()')
  // the token goes only into the Authorization header: no print, file or log of it
  for (const line of S.split('\n').filter((l) => /print\(|write\(|open\(/.test(l))) expect(line).not.toMatch(/token(s\[|\b)(?!_)/)
  expect(S).toContain("'uat_keys_left_on': left")
  expect(S).toContain("jsonb_array_length(c->'missing_keys') + jsonb_array_length(c->'missing_versions')")
})

test('writes only its own two key rows; compares canonical value, receipt, revision and both consumers', () => {
  const writes = [...S.matchAll(/\b(insert into|update|delete from)\s+([a-z_.]+)/gi)].map((m) => m[2].toLowerCase())
  expect(new Set(writes)).toEqual(new Set(['private.api_keys']))
  expect(S).toContain("f.fee_type = 'provider_current_tuition'")
  expect(S).toContain("e.action = 'pilot_write_v1'")
  expect(S).toContain("bad.append('projection_older_than_receipt')")
  expect(S).toContain("'website_equals_zoho': same")
  expect(S).toContain('return 1 if failed or left or cov else 0')
})
