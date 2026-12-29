// Guards: CF-247 s2271 Rebind-PreferInternationalView (COORD-S1 release 440 section 4): where configured, a course is bound to its newest own-code copy that proves the international view.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2271_rebind_international_view.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const f = fs.readdirSync('supabase/migrations').find((x) => x.endsWith('_cf247_s2271_rebind_international_view.sql'))
const sql = fs.readFileSync(`supabase/migrations/${f}`, 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2271_rebind_international_view.sql', 'utf8')

test('one rule key with no value and one function, checked before and after; nothing dropped, scheduled or temporary; no university or address', () => {
  expect(sql).toMatch(/^-- Replaces: security\.course_page_rebind_v1/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body.match(/create or replace function/gi)).toHaveLength(1)
  expect(body).toContain("'enum_list', '[\"international\"]'::jsonb")
  expect(body).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set_v1/)
  expect(body).toMatch(/s2271 pre-flight[\s\S]*s2271 read-back/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|cron\./i)
  expect(body).not.toMatch(/https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-/i)
})

test('the preference is one order term, on the reading of the copy\'s own bytes, only where configured; the course\'s own code is still required', () => {
  expect(body).toContain("v_intl := coalesce(security.reader_rule_v1(v_pid, 'all', 'bind_view_preference', '[]'::jsonb) ? 'international', false);")
  expect(body).toMatch(/security\.read_prints_register_code_v1\(v_pid, r\.output, v_code\)[\s\S]{0,400}order by \(v_intl and coalesce\(r\.sha = e\.content_hash and r\.output -> 'international_view' = 'true'::jsonb, false\)\) desc,\s+coalesce\(e\.captured_at, e\.created_at\) desc, e\.created_at desc limit 1;/)
})

test('the database proof compares both states, other universities, the copy with no international view, the lock and the receipts', () => {
  for (const s of ['(A/C)', '(B)', "'[\"domestic\"]'", "<> 'locked'", 'a rebind without its receipt', 'CF-DBTEST-PASSED s2271']) expect(dbt).toContain(s)
})
