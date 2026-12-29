// Guards: CF-247 s2251 Trace-OnDemandWrites (COORD-S1 releases 397 §2 and 424 §1): the record trace reads the write receipts of the on-demand writers (starts, closing dates, fees, links, English, entry, descriptions). Each is in the new key "writes" and in the existing "attempts" list in its existing shape; "last verified" is the newest write of a value still held, never one the validator calls invalid; a finding made before such a write is shown as overtaken by that receipt, not as open. Every other key, the diagnosis rules and the screen are unchanged. Reads only.
// Source contract on the migration, its rolled-back test and the screen that shows the trace (no database).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations'
const sql = fs.readFileSync(`${dir}/${fs.readdirSync(dir).find((f) => /_cf247_s2251_trace_ondemand_writes\.sql$/.test(f))}`, 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const read = body.slice(body.indexOf('create or replace function security.pim_field_receipts_v1'), body.indexOf('$function$;'))
const pairs = [...sql.matchAll(/o := \$o\$([\s\S]*?)\$o\$;\s*n := \$n\$([\s\S]*?)\$n\$;/g)].map((m) => ({ o: m[1], n: m[2] }))
const dbt = fs.readFileSync('supabase/tests/s2251_trace_ondemand_writes.sql', 'utf8')

test('checked against the live definition; five exact replacements; nothing written, dropped, scheduled or granted; G3 untouched', () => {
  expect(body).toContain("is distinct from '7bf052ba5c394441a9cc7274a5463e95' then")
  expect(pairs).toHaveLength(5)
  expect(sql.match(/not found once'; end if;/g)).toHaveLength(5)
  expect(body).not.toMatch(/\b(insert\s+into|update\s+(pipeline|catalogue)|delete\s+from|drop\s+\w+|truncate)\b|cron\.|\bgrant\b|create\s+temp/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|\bapi\./)
  expect(body).toContain('revoke all on function security.pim_field_receipts_v1(text, uuid, integer) from public, anon, authenticated, service_role;')
})

test('the receipts are found by the row\'s own id, for the rows the course holds or held for the field', () => {
  expect(read).toContain('stable security definer')
  expect(read).toContain("(x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1') and x.detail->>'row_id' = h.row_id")
  for (const t of ['course_intakes', 'course_fees', 'course_links', 'course_english_requirements', 'course_entry_requirements']) expect(read).toMatch(new RegExp(`from catalogue\\.${t} \\w where p_field [^\\n]*\\w\\.course_id = p_course`))
  expect(read).toContain("case when h.only_deadline then x.detail->>'field' = 'application_deadline'")
  expect(read).toContain('from pipeline.pilot_write_outcomes o')
})

test('additive: each replacement keeps the text it replaces, the output keeps every key and gains two', () => {
  const keep = (p) => p.o.split('\n').filter((l) => l.trim()).every((l) => p.n.includes(l.trim()))
  for (const p of pairs.slice(0, 4)) expect(keep(p), p.o.slice(0, 60)).toBe(true)
  expect(pairs[4].n).toBe("'state', v_state, 'attempts', v_items, 'writes', v_writes, 'absence_overtaken', v_over, 'absence', v_abs,")
})

test('last verified and overtaken findings need a value still held and a write that is not invalid', () => {
  const a = pairs[1].n
  expect(a).toContain("where w->>'row_status' = 'active' and not (w->>'took_out')::boolean and coalesce(w->'validator'->>'state', '') <> 'invalid'")
  expect(a).toContain("if v_new is not null and v_state->>'completeness' = 'verified'")
  expect(a).toContain("then 'withdrawn' else 'filled' end")
  expect(a).toContain('limit v_recent) q;')
  expect(pairs[2].n).toContain("(v_abs->>'classified_at')::timestamptz < (v_new->>'at')::timestamptz")
})

test('the screen shows the entries in its existing attempts list; no screen file is needed', () => {
  const ui = fs.readFileSync('src/RecordTrace.jsx', 'utf8')
  expect(ui).toContain('<dt>Processing attempts</dt>')
  for (const k of ['updated_at', 'state', 'source', 'model', 'attempts', 'cost_usd', 'reason']) { expect(ui).toContain(`a.${k}`); expect(pairs[1].n).toContain(`'${k}'`) }
})

test('the rolled-back test holds the release fixture and checks receipts of every on-demand action', () => {
  for (const k of ["'0100023'", '(A)', '(B)', '(C)', '(D)', '(E)', "interval '10 days'", 'q.rn <= 25', 'CF-DBTEST-PASSED s2251']) expect(dbt).toContain(k)
  expect(dbt).not.toMatch(/create\s+temp|insert\s+into|update\s+pipeline/i)
})
