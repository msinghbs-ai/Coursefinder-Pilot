// Guards: CF-247 s2076 UI-OnDemandRunNow (Platform Admin approval by name, 20 Dec 2026 about 11:20 AEDT; COORD-S1 release 62; design amendment
// 2026-12-20): stored-pages-only steps run from rank 4, other steps rank 6, no reason, no Firecrawl or OpenRouter toolset for stored-only, the container
// route recorded with typed holds for fields still parsed in the database or an edge function; guarded edits; Rule 0.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217190800_cf247_s2076_ui_ondemand_run_now.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2076_ui_ondemand_run_now.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')

test('the live bodies are edited where they were read, each edit point once', () => {
  expect(MIG).toContain("pg_temp.cf_edit_def('public.admin_ondemand_run_v1(jsonb,text[],text)'::regprocedure, 'd4630e724c3c3b7186dbe1d16dd276e1'")
  expect(MIG).toContain("pg_temp.cf_edit_def('public.admin_ondemand_requests_v1(uuid)'::regprocedure, 'fcac5529d61e744aae1914a3c7e1d4b6'")
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('rank 4 runs stored-pages-only steps; anything else needs rank 6; no reason; no toolset for stored-only', () => {
  expect(code).toContain("v_stored := v_steps <@ array['read', 'admit', 'validate', 'publish', 'report']::text[];")
  expect(code).toContain("if v_rank < 6 and not (v_rank >= 4 and v_stored) then")
  expect(code).toContain("'can_run', v_rank >= 6 or (v_rank >= 4 and v_stored)")
  expect(code).toContain("case when v_stored then array[]::text[] else array['firecrawl', 'openrouter'] end")
  expect(code).not.toMatch(/p_reason/)
})

test('the route names the container fields and holds the others with a typed reason, in C1 order', () => {
  expect(code).toContain("'field', 'fees', 'read', 'reader container fields_v1 through the controller cycle")
  expect(code).toContain("'field', 'intakes', 'read', 'reader container fields_v1 through the controller cycle")
  for (const [f, o] of [['links', 1], ['deadlines', 2], ['fee_schedules', 3]]) expect(code).toContain(`'field', '${f}', 'hold', 'HELD:FIELD_NOT_ON_CONTAINER_ROUTE', 'c1_order', ${o}`)
  expect(code).toContain("'route', r.preview->'route'")
})

test('the rolled-back proof runs as a rank 4 operator and checks the window, the steps and the refusal', () => {
  expect(DBT).toContain('coalesce(r.access_rank, r.rank) = 4')
  expect(DBT).toContain("raise exception '(2) a fetch run was accepted at rank 4'")
  expect(DBT).toContain("cardinality(v_tools) <> 0")
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2076")
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
  expect(code).not.toMatch(/https?:\/\//)
})
