// Guards: CF-247 s2080 Engine-OnDemandRunAPI (named by the Platform Admin, 20 Dec 2026 12:48 AEDT; COORD-S1 releases 65 and 66 item 5; design amendment A):
// the ondemand-run route signs in with the lane's own (ondemand, v1) key (s935), acts as the actor the key names through the Run now server functions,
// runs stored-only steps only, answers per-field status for the key's own requests, logs every call, and returns fixed error codes only; the key's
// value is kept in Supabase Vault and never returned; Rule 0.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217191100_cf247_s2080_engine_ondemand_run_api.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2080_engine_ondemand_run_api.sql', 'utf8')
const FN = fs.readFileSync('supabase/functions/ondemand-run/index.ts', 'utf8')
const EDGE = JSON.parse(fs.readFileSync('.github/edge-functions.json', 'utf8'))
const code = MIG.replace(/^\s*--.*$/gm, '')

test('the API is its own registered version with keys in the s935 key store; the edge function is listed without JWT', () => {
  expect(code).toContain("values ('ondemand', 'v1', 'ondemand-run', 'private.api_keys', false, 'active', 'On-demand run API v1',")
  expect(EDGE.functions['ondemand-run']).toBe(false)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  expect(code).toContain('comment on table pipeline.ondemand_api_actors is')
})

test('a lane key is issued to Vault only, to a Pipeline Operator actor, and the answer never carries the value', () => {
  expect(code).toContain("perform vault.create_secret(v_token, v_secret,")
  expect(code).toContain("v_token := null;")
  expect(code).toContain("'kept_in', 'Supabase Vault secret ' || v_secret")
  expect(code).toContain('if v_rank not between 4 and 5 then')
  expect(code).toContain("PASTE-S2080-ONDEMAND-KEY-PLATFORM.sql")
  expect(code).not.toMatch(/'token', v_token|v_token\)\s*;\s*$/m)
})

test('the API acts as the key actor through the Run now server functions, stored-only steps only, own requests only', () => {
  expect(code).toContain("perform set_config('request.jwt.claim.sub', a.actor_user_id::text, true);")
  expect(code).toContain("v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', to_jsonb(v_ids)), v_steps, p_action);")
  expect(code).toContain("r := public.admin_ondemand_requests_v1(v_req)->'requests'->0;")
  expect(code).toContain("v_stored constant text[] := array['read', 'admit', 'validate', 'publish', 'report'];")
  expect(code).toContain("q.requested_by = a.actor_user_id")
  expect(code).toContain('grant execute on function public.ondemand_api_v1(text, text, jsonb) to service_role;')
})

test('the edge function signs in with the ondemand v1 key, logs every call and returns fixed codes only', () => {
  expect(FN).toContain('svc.rpc("api_key_auth_v1", { p_platform: "ondemand", p_version: "v1"')
  expect(FN).toContain('svc.rpc("api_request_log_v1", { p_platform: "ondemand", p_version: "v1"')
  expect(FN).toContain('svc.rpc("ondemand_api_v1"')
  expect(FN).toContain('if (msg.startsWith("INVALID_INPUT:")) return fail(400, "INVALID_INPUT"')
  expect(FN).not.toMatch(/error\.message\s*\}|detail:\s*msg\b|JSON\.stringify\(error\)/)
  expect(FN).not.toMatch(/svc\.schema\(/)
})

test('the rolled-back proof issues, signs in, previews, runs and reads status, and checks the refusals', () => {
  expect(DBT).toContain("raise exception '(2) issuing did not stop on the key platform check'")
  expect(DBT).toContain("raise exception '(2) the issue answer carries a key value'")
  expect(DBT).toContain("raise exception '(4) a fetch step was not refused'")
  expect(DBT).toContain("raise exception '(4) another actor''s request was found'")
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2080")
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})
