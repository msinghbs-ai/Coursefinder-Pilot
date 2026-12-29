// Guards: CF-247 s2295 Intakes-FamiliesOfOwnCalendar (COORD-S1 release 479 section 1): the start writer hands the gate the period families of the row's own university only.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2295_intake_families_own_calendar.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2295_'))}`, 'utf8')
const BEFORE = fs.readFileSync('tests/fixtures/s2295/apply.before.sql', 'utf8')
const md5 = (t) => crypto.createHash('md5').update(t.match(/AS \$function\$([\s\S]*)\$function\$/)[1]).digest('hex')
const pairs = [...M.matchAll(/a := \$a\$([\s\S]*?)\$a\$;\n\s+b := (?:\$b\$([\s\S]*?)\$b\$|'');/g)]
let now = BEFORE
for (const [, a, b] of pairs) { expect(now.split(a).length).toBe(2); now = now.replace(a, () => b || '') }

test('three places of the writer change and nothing else; checked by md5 before and after', () => {
  expect(pairs).toHaveLength(3)
  expect(M.slice(M.indexOf('do $pre$'), M.indexOf('end $pre$;'))).toContain(md5(BEFORE))
  expect(M.slice(M.indexOf('do $post$'))).toContain(md5(now))
})

test('the families are read for each row from its own university, before the gate, once a university', () => {
  expect(BEFORE).toContain("where z.kind = 'intake_calendar' and z.status = 'approved') pp")
  expect(now).not.toContain('calendar_dated_periods_v2(pp.provider_id)')
  const own = now.indexOf('if not v_ownf ? p.provider_id::text then'), fams = now.indexOf('v_fams := array(select jsonb_array_elements_text(v_ownf->(p.provider_id::text))'), gate = now.indexOf('v_gate := security.intake_fill_gate_v2(p.intake_id')
  expect(own).toBeGreaterThan(now.indexOf('for p in select * from security.intake_dates_plan_v3')); expect(fams).toBeGreaterThan(own); expect(gate).toBeGreaterThan(fams)
  expect(now).toContain("union select z.w from (select regexp_replace(lower(btrim(x)), '[ _-]*[0-9]+$', '') w from unnest(coalesce(p.periods, '{}'::text[])) x) z\n                       where z.w ~ '^[a-z][a-z _-]*$');")
  expect(now.match(/calendar_dated_periods_v2\(p\.provider_id\)/g)).toHaveLength(1); expect(now.match(/v_fams := /g)).toHaveLength(1)
})

test('the gate is not changed; Admit now is checked to read its own university; the held rows become due and nothing else of them changes', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/create or replace function|pg_get_functiondef\('security\.intake_fill_gate/i)
  expect(code).toContain("strpos(prosrc, 'from security.calendar_dated_periods_v2(p_provider) s')")
  expect(code.match(/\bupdate\s+(pipeline|catalogue)\.\w+/gi)).toEqual(['update pipeline.course_intake_dates'])
  expect(code).toContain("set next_revisit_at = now() where d.outcome = 'skipped' and d.next_action = 'term_family_not_bound' and d.next_revisit_at is null;")
})

test('housekeeping; no catalogue value', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|insert\s+into/i)
  expect(code).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/|\.edu\b|semester|trimester|intake (february|july)/i)
  expect(M).toMatch(/^-- Replaces: security\.intake_dates_apply_v1/m); expect(M).toMatch(/^-- Retires: nothing$/m); expect(M).toContain('set local lock_timeout')
})
