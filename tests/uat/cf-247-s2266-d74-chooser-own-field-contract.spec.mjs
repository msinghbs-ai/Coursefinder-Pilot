// Guards: CF-247 s2266 D74-ChooserOwnField (COORD-S1, 29 Dec 2026 20:30): the scheduled tick's chooser asks the rule the field's own writer asks (s2260), for closing dates, duration and delivery; nothing else in it changes and it writes nothing.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2266_d74_chooser_own_field.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const sql = fs.readFileSync('supabase/migrations/20261217229864_cf247_s2266_d74_chooser_own_field.sql', 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')
const fn = sql.match(/CREATE OR REPLACE FUNCTION security\.d74_extra_candidates_v1\([\s\S]*?AS \$function\$([\s\S]*?)\$function\$/)[1]

test('one function, its live md5 checked, after s2260; nothing dropped, no schedule or setting, no catalogue value', () => {
  expect(code.match(/create or replace function/gi)).toHaveLength(1)
  expect(code.slice(code.indexOf('$post$'))).toContain(crypto.createHash('md5').update(fn).digest('hex'))
  expect(code).toMatch(/!~ 's2260' then/)
  expect(sql).toMatch(/^-- Replaces: the all-module condition inside security\.d74_extra_candidates_v1$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(code).not.toMatch(/\bdrop\s+|\btruncate\b|\bdelete\s+from\b|create\s+(temp|table)|cron\.|https?:|\b\d{6}[A-Z]\b/i)
  expect(fn).not.toMatch(/\b(insert|update|delete)\s+(into|from|pipeline|catalogue)/i)
})

test('each field asks its own rule: the closing date its intakes module in both places, the others a switched-on setup on the running build; no all-module call is left', () => {
  const calls = [...fn.matchAll(/d74_job_mapping_qualified_v1\(\w+\.provider_id, \w+\.job_id(, [^\n]*)?/g)]
  expect(calls).toHaveLength(3)
  for (const c of calls) expect(c[1]).toMatch(/^, (\(select s\.module from pipeline\.mapping_module_state s where s\.provider_id = \w\.provider_id and s\.module = 'intakes'\)|s\.module\))/)
  expect(fn).toContain("rj.reader_build = (select security.reader_build_intended_v1() ->> 'build')")
  expect(fn).toContain('join qualified q using (provider_id, job_id, field)')
})

test('the rows the newly offered jobs would write are proved too: the real writer, every job, no domestic page and not the course on hold', () => {
  const t = fs.readFileSync('supabase/tests/s2266_d74_chooser_written_rows.sql', 'utf8')
  expect(t).toContain("raise exception 'CF-DBTEST-PASSED s2266 rows:")
  expect(t).toContain('security.d74_deadline_batch_v1(c.pid, c.jid, v_year, 40, null::uuid[])')
  expect(t).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
})
