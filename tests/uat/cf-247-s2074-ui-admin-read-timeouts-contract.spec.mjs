// Guards: CF-247 s2074 UI-AdminReadTimeouts (Platform Admin approval by name, 20 Dec 2026, COORD-S1 release 60 §2): the evidence list, the Universities page
// and the governed university console answer inside the existing statement budget; query, index and paging only; guarded edits of the live bodies; no
// catalogue value, setting, role floor or consumer (G3) object changed; the rolled-back proof compares every page with the read's definition; Rule 0.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217190600_cf247_s2074_ui_admin_read_timeouts.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2074_ui_admin_read_timeouts.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')

test('both live bodies are edited only where they were read, each edit point found exactly once', () => {
  expect(MIG).toContain("pg_temp.cf_edit_def('security.admin_evidence_page(jsonb)'::regprocedure, '7ab917871c6161dc3449d6625ebb2350'")
  expect(MIG).toContain("pg_temp.cf_edit_def('public.admin_layer23(text,jsonb)'::regprocedure, 'eb0fb7678aff76a9d705710bd0a931e6'")
  expect(MIG).toMatch(/fragment % must occur exactly once/)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('the evidence list finds a narrowed page through the indexes and classifies only that page; every other request reads as before', () => {
  expect(code).toContain("v_paged := not v_fast and v_sort = 'captured' and v_direction = 'desc'")
  expect(code).toContain('and v_layer is null and v_job_status is null and v_status is null and v_extraction_state is null and v_freshness is null')
  expect(code).toContain('(not v_paged or e.id = any(v_page_ids)) and')
  expect(code).toContain("when v_paged then v_total else (select count(*) from filtered) end")
  expect(code).toContain('limit v_limit offset case when v_paged then 0 else v_offset end')
  expect(code).toContain("order by e.captured_at desc nulls last, e.id limit $7 + $8) x order by x.captured_at desc nulls last, x.id limit $7 offset $8")
  expect(code).toContain("alter function security.admin_evidence_page(jsonb) set plan_cache_mode = 'force_custom_plan'")
  expect(code).toContain('create index if not exists evidence_artifacts_source_captured_idx on pipeline.evidence_artifacts (source_id, captured_at desc nulls last, id)')
  expect(code).toContain('create index if not exists evidence_entity_links_provider_idx on pipeline.evidence_entity_links (provider_id, evidence_id)')
})

test('the Universities page counts Layer 4 items without building their detail', () => {
  expect(code).toContain('security.layer4_inbox_items_v2(null, null, null, false) i where i.provider_id is not null group by 1, 2')
  expect(DBT).toContain('except select l.provider_id, count(*) from security.layer4_inbox_items_v2(null, null, null, false)')
})

test('no catalogue value, setting, role floor or consumer object in the change', () => {
  expect(code).not.toMatch(/https?:\/\//i)
  expect(code).not.toMatch(/\b[0-9]{5,6}[A-Z]\b/)
  expect(code).not.toMatch(/platform_toolset_settings|current_role_rank|website_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
})

test('the rolled-back proof times each named read signed in, against the live budget, and compares every page with the definition', () => {
  expect(DBT).toContain("rolname = 'authenticated' and c like 'statement_timeout=%'")
  for (const c of ['country', 'country_page2', 'university', 'university_country', 'source', 'address']) expect(DBT).toContain(`'${c}'`)
  expect(DBT).toContain("'universities', 'one_university'")
  expect(DBT).toContain("public.admin_adapter_builder_basics('basics'")
  expect(DBT).toContain('the page differs from the definition')
  expect(DBT).toMatch(/is not inside the % ms budget/)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2074")
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})
