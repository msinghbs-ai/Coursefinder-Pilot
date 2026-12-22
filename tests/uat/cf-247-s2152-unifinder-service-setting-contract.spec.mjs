// Guards: COORD-S1 release 126 item 2 with its addendum (Platform Admin 22 Dec 2026 06:18, "Use the cascading model already configured in the platform"; release 128 §1; Engine-UniFinderRoute):
// UniFinder routes through the service named by the setting unifinder.ai_service (G2), never a fixed service, and a held route hands out nothing.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217200200_cf247_s2152_unifinder_service_setting.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2152_unifinder_service_setting.sql', 'utf8')

test('the service is a setting with a label, unit and used_by; the lane reads it and refuses a held route', () => {
  expect(code).toContain("values ('pipeline', 'unifinder.ai_service', 'UniFinder: AI service it routes through',")
  expect(code).toContain("'security.unifinder_lane_v1 (s2152)'")
  expect(code).toContain("security.toolset_setting('pipeline', 'unifinder.ai_service') #>> '{}'")
  expect(code).toContain("if coalesce((v_route->>'held')::boolean, true) then")
  expect(code).toContain("'refused', 'UNIFINDER_ROUTE_HELD'")
  expect(code).toContain("'refused', 'UNIFINDER_SERVICE_NOT_SET'")
  expect(code).toContain("'ee9a7fea3c50c56ac92a1fde533bf71d'")
})

test('no model id, prompt wording or qualification row in the migration', () => {
  expect(code).not.toMatch(/qwen|mistral|mimo|openai\/|anthropic\//i)
  expect(code).not.toMatch(/ai_route_qualifications|admin_ai_qualification_set_v1|unifinder_prompts\s*\(/i)
})

test('the rolled-back test proves the held route, the service route and the empty setting', () => {
  for (const k of ["'(1) a held route handed out: %'", "'(2) the lane did not give the service''s route: %'", "'(3) an empty setting did not refuse: %'", "raise exception 'CF-DBTEST-PASSED s2152"]) expect(DBT).toContain(k)
})

test('nothing dropped or deleted, no consumer API, Decision 260 lines', () => {
  const outside = code.replace(/\$e\$[\s\S]*?\$e\$/g, '').replace(/\$rb\$[\s\S]*?\$rb\$/g, '')
  expect(outside).not.toMatch(/^\s*(drop|delete|truncate|update)\b/im)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
