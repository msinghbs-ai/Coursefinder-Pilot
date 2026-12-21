// Guards: SS-Programme-Control PC-20261221-0316-R90 C6 acceptance finding (UNTETHER-01 C6): every signed-in caller of the C6 reader rule draft
// routes is held to its rank (never current_user inside a SECURITY DEFINER function); a first global value rolls back to absent through the one
// writer; a qualification is bound to its exact draft.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217193600_cf247_s2101_c6_caller_rank_first_global_rollback.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2101_c6_caller_rank_first_global_rollback.sql', 'utf8')

test('caller rank: the service role or a direct session with no request identity; every other caller holds the rank', () => {
  expect(code).toContain("select coalesce(auth.role(), '') = 'service_role'")
  expect(code).toContain("and session_user in ('postgres', 'supabase_admin'))")
  expect(code).toContain("revoke all on function security.caller_is_direct_or_service_v1() from public, anon, authenticated;")
  for (const n of ['< 4 then  -- CF-247 s2101', '< 6 then  -- CF-247 s2101', '< 1 then  -- CF-247 s2101']) expect(code).toContain(`if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) ${n}`)
  expect(code).toContain("strpos(pg_get_functiondef(s::regprocedure), 'current_user <> ''postgres''') > 0")
})

test('a first global value rolls back to absent: its own row only, through the one writer, fenced to that write, read back', () => {
  expect(code).toContain("coalesce(current_setting('cf.reader_rule_first_set_rollback', true), '') is distinct from (p_field || '.' || p_key)")
  expect(code).toContain("r.id = (d.activation->'result'->>'id')::bigint")
  expect(code).toContain("perform set_config('cf.reader_rule_first_set_rollback', d.field || '.' || d.rule_key, true);")
  expect(code).toContain("perform set_config('cf.reader_rule_first_set_rollback', '', true);")
  expect(code).toContain("raise exception 'ROLLBACK_READBACK: draft % did not return its scope to its base', p_id;")
})

test('a qualification is bound to the draft id and value; activation refuses an unbound review (definitions pinned)', () => {
  expect(code).toContain("or p_qualification->>'value_sha256' is distinct from encode(sha256(convert_to(coalesce(d.value::text, 'null'), 'UTF8')), 'hex')")
  expect(code).toContain("raise exception 'INVALID_INPUT: draft % has no qualification bound to it; review it again', p_id using errcode = '22023';")
  for (const m of ['5f3ad7c9a6874e35bc757ac245df1470', '4d9ca65086b94b75e75cea770478a866', 'bcfe264ae374651ddd066fba7d4ccd08', '6f18a80903a979cae3b80e7aabde6c4f',
    'aaef4b60e04fb4c40d484d3ed2e88461', 'bbc2d05f880ad825f2bda59dc3ef126d']) expect(code).toContain(`'${m}'`)
})

test('the rolled-back database test acts as real signed-in identities and covers each control', () => {
  expect(DBT).toContain("perform set_config('role', 'authenticated', true);")
  for (const k of ["'anonymous called the entry point'", "'a rank-2 user saved a draft'", "'the author reviewed their own draft'", "'a Pipeline Operator activated a draft'",
    "'a draft was qualified with no qualification'", "'a draft was qualified with a qualification of another value'", "'a draft with an unbound review was activated'",
    "'the first global value did not go live: %'", "'a Pipeline Operator rolled back a draft'", "'the first global value did not return to absent: %'",
    "'the roll back was not logged with its before value'", "'the writer removed a global rule outside a roll back'", "'a stale first global value was rolled back'",
    'CF-DBTEST-PASSED s2101']) expect(DBT).toContain(k)
})

test('no catalogue value, no drop or delete, no consumer API change; no draft or rule written by the migration', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|insert into pipeline\.reader_rule|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
