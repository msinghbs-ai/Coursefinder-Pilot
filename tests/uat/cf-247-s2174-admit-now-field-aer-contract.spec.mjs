// Guards: CF-247 s2174 Untether-Core (COORD-S1 release 168 items 1 and 3): Admit now takes aer, reads a university's own-site stored entry sources through the live container route entry_tables_v1 with its configuration, records proposals with Layer 4, runs the native adapter only on the items that reading recorded and only on container rows, and retires the model-as-value entry reader
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217202100_cf247_s2174_admit_now_field_aer.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2174_admit_now_field_aer.sql', 'utf8')

test('the request takes aer alone or with the others; no fields keeps the three basic fields; definitions pinned', () => {
  for (const m of ['bfe0c883af83b48d8a09e9b180d12945', '551ee785cc1edbf16cfb3aa4d2f330ac', '8d6e24dd36fa6721fcb21f13c0d9f6e9', '6f6776c954c1ccc4b6e1593be06f53ea']) expect(code).toContain(`'${m}'`)
  expect(code).toContain("not in ('links', 'fees', 'intakes', 'deadline', 'aer'))) then")
  expect(code).toContain("unnest(array['links', 'fees', 'intakes', 'deadline', 'aer']) with ordinality a(f, i)")
  expect(code).toContain("and f = any (array['links', 'fees', 'intakes']))")
  expect(code).toContain("v_steps text[] := array['deadline', 'aer'];")
  expect(code).toContain("when 'aer' then security.admit_now_aer_v1(u.id) end;")
  expect(code).toContain('if u.phase is null and u.field_step is null then')
})

test('the read is the live container route with the university configuration: own-site stored copies only, no model, no fetch', () => {
  expect(code).toContain("and security.provider_page_host_v1(u.provider_id, s.url) = 'own'")
  expect(code).toContain('v_sub := security.aer_container_submit_v1(v_src,')
  expect(code).toContain('v_out := security.aer_container_admit_v1(x.job);')
  expect(code).not.toMatch(/ai_route_v1|svc_entry_matrix_next\(|firecrawl|net\.http/i)
  expect(code).toContain("security.pipeline_num_v1('admit_now.aer_read_checks', 30)")
})

test('Layer 4: the native adapter decides only the items this reading recorded, and never an item holding a row the container did not read', () => {
  expect(code).toContain("where o.job_id::text in (select jsonb_array_elements_text(v_jobs)) and o.record_status like 'recorded:%'")
  expect(code).toContain("and li.status = 'pending' and li.field_code = any (security.aer_review_kinds_v1()));")
  expect(code).toContain("coalesce(m.provenance->>'worker', '') <> 'reader-container') then")
  expect(code).toContain("v := security.admit_now_hold_v1(v, 'LAYER4_ROWS_NOT_FROM_CONTAINER'); continue;")
  expect(code).toContain('perform security.aer_decision_adapter_v1(i);')
  const guard = code.indexOf("'LAYER4_ROWS_NOT_FROM_CONTAINER'"), call = code.indexOf('perform security.aer_decision_adapter_v1(i);')
  expect(guard).toBeGreaterThan(-1)
  expect(call).toBeGreaterThan(guard)
})

test('release 168 item 3: runs queued for the model path are closed with the reason and history kept; its lease is retiring', () => {
  expect(code).toContain("error = 'closed: model-as-value entry reader retired (CF-247 s2174, release 168 item 3)'")
  expect(code).toContain("set previous_results = previous_results || jsonb_build_array(jsonb_build_object('closed', true")
  expect(code).toContain("where kind = 'function' and name = 'public.svc_entry_matrix_next' and status = 'active';")
  expect(code).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(table|function|view|column)\b/i)
})

test('housekeeping, G2 setting, read-back and the rolled-back test', () => {
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(code).toContain("'admit_now.aer_read_checks', 'Admit now: looks at an academic entry read before recording it'")
  expect(code).toMatch(/do \$rb\$[\s\S]*s2174 read-back[\s\S]*end \$rb\$;/)
  expect(code).toContain("revoke all on function security.admit_now_aer_v1(uuid) from public, anon, authenticated;")
  for (const k of ['(1)', '(2)', '(3)', '(4)', '(5)', '(6)', '(7)', "raise exception 'CF-DBTEST-PASSED s2174_admit_now_field_aer"]) expect(DBT).toContain(k)
})
