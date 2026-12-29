// Guards: CF-247 s2251 Trace-OnDemandWrites (COORD-S1 releases 397 §2 and 424 §1): the record trace reads the write receipts of the rows a course holds; a receipt that does not stand, or that the validator found invalid, moves nothing; the diagnosis is unchanged; no screen moves.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2251_trace_ondemand_writes.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find(f => f.endsWith('_cf247_s2251_trace_ondemand_writes.sql')), 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const helper = body.slice(body.indexOf('create or replace function security.pim_field_writes_v1'), body.indexOf('$function$;'))
const trace = body.slice(body.indexOf('do $s2251$'), body.indexOf('end $s2251$;'))
const dbt = fs.readFileSync('supabase/tests/s2251_trace_ondemand_writes.sql', 'utf8')
const screen = fs.readFileSync('src/RecordTrace.jsx', 'utf8')

test('housekeeping header; one function replaced after its live md5 is checked; nothing dropped, deleted, written or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: security\.pim_record_trace_v1 \(md5 7bf052ba\)/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(sql).toMatch(/^-- Guards: tests\/uat\/cf-247-s2251-trace-ondemand-writes-contract\.spec\.mjs/m)
  expect(body).toContain("'7bf052ba5c394441a9cc7274a5463e95'")
  expect(body.match(/create or replace function/gi)).toHaveLength(1)
  expect(body).not.toMatch(/create\s+(temp|table|index|view|trigger)|alter\s+table|\bdelete\s+from\b|\bdrop\s+|\btruncate\b|\binsert\s+into\b|\bupdate\s+(pipeline|catalogue)\./i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/cron\.(schedule|unschedule|alter_job)|platform_toolset_settings|reader_rule_set_v1\(/)
  // RULE 0 §5: no university, address, course code or row id
  expect(body).not.toMatch(/https?:|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('the receipts read: read only, by row through the receipt index, for the server only', () => {
  expect(helper).toMatch(/language sql\s+stable security definer\s+set search_path to ''/)
  expect(helper).toContain("(e.detail->>'row_id') = k.row_id")
  expect(helper).toContain("((e.detail->>'contract') = 'pilot_write_v1' or e.action = 'pilot_write_v1')")
  expect(helper).toContain("not in ('withdraw', 'reverse')")
  expect(helper).toContain("j.n = 1 and j.stands and j.outcome is distinct from 'invalid'")
  expect(helper).toContain('count(*) = count(at) then min(at)')
  expect(body).toContain('revoke all on function security.pim_field_writes_v1(uuid, text, integer) from public, anon, authenticated, service_role;')
})

test('the trace: three exact replacements; only a held value moves its date or its finding; the diagnosis code is not touched', () => {
  expect(trace.match(/\$o\$/g)).toHaveLength(6)
  expect(trace).toMatch(/not found once/)
  expect(trace).toContain("if v_state->>'completeness' = 'verified' then")
  expect(trace).toContain("(v_wr->>'every_row_written_since')::timestamptz > coalesce(")
  expect(trace).toContain("(v_abs->>'classified_at')::timestamptz < (v_wr->>'last_written_at')::timestamptz")
  expect(trace).toContain("'absence_superseded', v_abs_old")
  expect(trace).not.toMatch(/v_class\s*:=|v_cause\s*:=|v_rc\s*:=|v_actions\s*:=/)
})

test('no screen moves: the receipt lines carry what the attempts list already prints, and never claim a recovery', () => {
  for (const k of ['id', 'state', 'source', 'attempts', 'model', 'cost_usd', 'evidence_id', 'updated_at', 'reason']) expect(trace).toContain(`'${k}'`)
  expect(screen).toContain("att.map(a=><li key={a.id}>{when(a.updated_at)} · {word(a.state)}")
  expect(screen).toContain("some(a=>a.state==='filled')")
  expect(trace).toContain("then 'taken_down' when")
  expect(trace).toContain("then 'written' else 'no_longer_held' end")
  expect(trace).not.toMatch(/'state',\s*(case[^\n]*)?'filled'/)
})

test('the rolled-back proof rebuilds the function that was live and compares every field', () => {
  expect(dbt).toMatch(/^-- Guards: CF-247 s2251/)
  expect(dbt).toContain("is distinct from '7bf052ba5c394441a9cc7274a5463e95'")
  for (const p of ['(A)', '(B)', '(C)', '(D)', '(E)']) expect(dbt).toContain(`s2251 ${p}`)
  expect(dbt).toMatch(/raise exception 'CF-DBTEST-PASSED s2251/)
  expect(dbt).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
})
