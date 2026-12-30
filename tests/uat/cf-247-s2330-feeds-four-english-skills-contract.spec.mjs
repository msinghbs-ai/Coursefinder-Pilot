// Guards: CF-247 s2330 Feeds-FourEnglishSkills: both v3 feeds send the score held for each English skill beside today's fields; v1 and v2 are untouched.
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'
import { createHash } from 'node:crypto'

const sql = readFileSync('supabase/migrations/20261217230930_cf247_s2330_feeds_four_english_skills.sql', 'utf8')
const doc = JSON.parse(readFileSync('docs/api/v3/field-dictionary.json', 'utf8'))
const live = 'tests/fixtures/untether-acceptance/live/security.course_v3_fields_v1'

test('the change is the two edits of one v3 function, and stops when a v3 feed is frozen', () => {
  let s = readFileSync(`${live}.sql`, 'utf8')
  for (const [, a, b] of sql.matchAll(/\$a\$([\s\S]*?)\$a\$,\s*\$b\$([\s\S]*?)\$b\$/g)) { expect(s.split(a)).toHaveLength(2); s = s.replace(a, () => b) }
  expect(s).toBe(readFileSync(`${live}.after-s2330.sql`, 'utf8')); expect(createHash('md5').update(s).digest('hex')).toBe(JSON.parse(readFileSync('tests/fixtures/untether-acceptance/functions.json', 'utf8')).patched['security.course_v3_fields_v1'].md5)
  expect(sql).toContain('a v3 feed is frozen'); expect(sql).not.toMatch(/website_v2_|zoho_v2_/)
})

test('a score is sent as held and never worked out', () => {
  expect(sql).toContain("jsonb_typeof(r.component_scores->k) = 'number' then r.component_scores->k end"); expect(sql).toContain("case when count(z.v) > 0 then jsonb_object_agg(z.k, z.v) end")
  expect(sql).not.toMatch(/minimum_each|minimum_communication/)
})

test('every v3 action that sends English describes the new field', () => {
  const at = (n) => [...doc.fields, ...doc.pending_fields].filter((f) => f.field_path.endsWith(`english_requirements[].${n}`)).map((f) => `${f.api_surface} ${f.endpoint}`).sort()
  expect(at('subtest_scores')).toEqual(at('subtest_grades')); expect(at('subtest_scores').length).toBe(5)
})

test('the database proof reads every v3 answer for a known course and fails when one does not hold it; both v2 feeds are compared', () => {
  const t = readFileSync('supabase/tests/s2330_feeds_four_english_skills.sql', 'utf8')
  for (const w of ['Website v3 course', 'Zoho v3 course', 'Website v3 search', 'Zoho v3 search', 'Zoho v3 courses']) expect(t).toContain(`('${w}', `)
  expect(t).toContain('the answer does not hold the test'); expect(t).toContain('= cardinality(v_keys)) <> 5 or v_nulls < 5')
  for (const w of ['public.website_v2_course(v_keys[i])', 'public.zoho_v2_course(v_keys[i])', 'public.zoho_v2_courses(v_keys[i:i])']) expect(t).toContain(w)
})
