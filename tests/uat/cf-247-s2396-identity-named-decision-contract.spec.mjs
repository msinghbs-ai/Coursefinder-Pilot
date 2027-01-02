// Guards: CF-247 s2396 Identity-NamedDecision (engine test 6): a recorded decision with a printed sentence proves a course's page only where steps 1 to 3 find no proof, never over a hold, and two people stand behind it
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'

const sql = readFileSync('supabase/migrations/20261217231113_cf247_s2396_identity_named_decision.sql', 'utf8').replace(/^\s*--.*$/gm, '')
const decide = sql.slice(sql.indexOf('function security.course_identity_decide_v1'), sql.indexOf('comment on function security.course_identity_decide_v1'))

test('four places of the live definition, each once, and the decision comes last and never over a hold', () => {
  expect(sql).toContain("is distinct from '2970453732e470e2f4e64b1bd67006aa'")
  expect(sql).toContain('is not found exactly once')
  expect(sql).toContain('more than the four places changed')
  expect(sql.match(/if v_pool is null then v_named := security\.course_identity_named_v1/g)).toHaveLength(2)
  expect(sql.match(/'named_decision'::text, 4, null::text/g)).toHaveLength(2)
})

test('the sentence must stand on the copy that is judged, and two decisions never choose', () => {
  expect(sql).toMatch(/strpos\(regexp_replace\(coalesce\(p_text, ''\), '\\s\+', ' ', 'g'\), d\.quote\) > 0\s+having count\(distinct d\.course_id\) = 1/)
  expect(sql).toContain('where withdrawn_at is null')
})

test('every refusal is by name; without p_apply nothing is recorded', () => {
  for (const r of ['DECIDER_IS_THE_CHECKER', 'COURSE_NOT_ACTIVE', 'NO_STORED_COPY', 'NOT_THE_UNIVERSITYS_OWN_PAGE', 'DOMESTIC_PAGE', 'QUOTE_NOT_ON_THE_COPY', 'PAGE_PROVES_ANOTHER_COURSE', 'PAGE_HELD_',
    'NOT_THE_COURSES_BOUND_PAGE', 'PAGE_IS_ALSO_ANOTHER_COURSES', 'QUOTE_STANDS_ON_ANOTHER_COURSES_PAGE', 'SECOND_PAGE_REQUIRED', 'SECOND_PAGE_NOT_USABLE', 'SECOND_QUOTE_NOT_ON_ITS_PAGE']) expect(decide).toContain(r)
  expect(decide).toContain('p_apply boolean default false')
  expect(decide.indexOf('if not coalesce(p_apply, false) then')).toBeLessThan(decide.indexOf('insert into pipeline.course_identity_decisions'))
  expect(sql).toContain('check (lower(btrim(decided_by)) <> lower(btrim(checked_by)))')
})

test('closed to anon and signed-in users, nothing dropped or deleted, no catalogue value written', () => {
  expect(sql.match(/from public, anon, authenticated;/g)).toHaveLength(4)
  expect(sql).toContain('enable row level security')
  expect(sql).not.toMatch(/\b(drop|truncate|delete from|cron\.)\b/i)
  expect(sql).not.toMatch(/(update|insert into)\s+catalogue\./i)
})
