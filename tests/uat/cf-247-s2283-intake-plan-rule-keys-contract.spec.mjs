// Guards: CF-247 s2283 IntakePlan-RuleKeysWakeRows (COORD-S1 release 464 section 1): the calendar planner's fingerprint holds the two rule keys the fill gate reads, so a refused start wakes when one is set.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2283_intake_plan_rule_keys.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2283_'))}`, 'utf8')
const LIVE = fs.readFileSync('tests/fixtures/s2283/intake_dates_plan_v3.live.sql', 'utf8')
const body = (t) => t.match(/AS \$function\$([\s\S]*)\$function\$/)[1], md5 = (t) => crypto.createHash('md5').update(body(t)).digest('hex')
const pairs = [...M.matchAll(/a := \$a\$([\s\S]*?)\$a\$;\n\s+b := \$b\$([\s\S]*?)\$b\$;/g)]
let now = LIVE
for (const [, a, b] of pairs) { expect(now.split(a).length).toBe(2); now = now.replace(a, () => b) }

test('five places of the live planner change and nothing else; checked by md5 before and after', () => {
  expect(pairs).toHaveLength(5)
  expect(M.slice(M.indexOf('do $pre$'), M.indexOf('end $pre$;'))).toContain(md5(LIVE))
  expect(M.slice(M.indexOf('do $post$'))).toContain(md5(now))
})

test('both keys the gate reads and no other; a key with no value or an empty list adds nothing', () => {
  const sets = pairs[0][2]
  expect(sets).toContain("(values ('companion_pages'), ('year_context_words')) q(k)")
  expect(sets).toContain("security.reader_rule_v1(prov.provider_id, 'intakes', q.k, null)")
  expect(sets).toContain("where jsonb_typeof(x.v) = 'array' and x.v <> '[]'::jsonb"); expect(sets).toContain("), '')")
  // the suffix is the last part of the stored and of the compared fingerprint alike
  const cmp = now.slice(now.indexOf('and not exists (select 1 from pipeline.course_intake_dates d where d.intake_id = i.id'), now.indexOf(') q0) q'))
  expect(cmp).toContain("case when pd.sfx then ';pagedate=1' else '' end || sets.rkeys)")
  expect(now).toContain("case when r.pdsfx then ';pagedate=1' else '' end || case when r.start_date is null then r.rkeys else '' end);")
  expect(cmp).toContain("or sets.rkeys <> '' and i.start_date is not null and d.inputs_fp is not distinct from")
  expect(cmp).toContain('and (d.next_revisit_at is null or d.next_revisit_at > now()))')
})

test('the gate is not touched; housekeeping; no catalogue value', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/function security\.intake_fill_gate/i)
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|\bgrant\b|create\s+temp|insert\s+into|update\s+pipeline/i)
  expect(code).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/|\.edu\b|semester|trimester/i)
  expect(M).toMatch(/^-- Replaces: security\.intake_dates_plan_v3/m); expect(M).toMatch(/^-- Retires: nothing$/m)
})
