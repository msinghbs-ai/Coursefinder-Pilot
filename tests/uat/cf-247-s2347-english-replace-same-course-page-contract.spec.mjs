// Guards: CF-247 s2347 EnglishReplace-SameCoursePage (COORD-S1 releases 591 sections 2 and 5, 593 section 1): a live English score gives way to the one on the same course page under another address, or on
// the course's own bound page of record proved by code. Another course's page, a page proved by its title alone, a past edition and a live copy that is not older stay refused by name.
// Database half: supabase/tests/s2347_english_replace_same_course_page.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = fs.readFileSync('supabase/migrations/20261217230883_cf247_s2347_english_replace_same_course_page.sql', 'utf8'), CODE = MIG.replace(/--.*$/gm, '')
const FN = CODE.slice(CODE.indexOf('create function security.admit_now_replace_guard_v2('), CODE.indexOf('$function$;'))

test('the first guard decides first; only "another document" is looked at again, in this order: same page, own binding, code, edition, age', () => {
  const at = (s) => { const i = FN.indexOf(s); expect(i, s).toBeGreaterThan(0); return i }
  const order = ['security.admit_now_replace_guard_v1(p_live_evidence, p_new_evidence)', "if v_why is distinct from 'LIVE_FROM_ANOTHER_DOCUMENT' then return v_why", 'security.d74_same_course_page_v2(v_provider, o.source_url, n.source_url) is not true',
    "g.course_id = p_course and g.status = 'bound' and g.evidence_id = p_new_evidence", "g.course_id <> p_course and g.status = 'bound' and g.evidence_id = p_new_evidence", 'i.course_id = p_course and i.step in (1, 2)', "'OWN_PAGE_NOT_PROVED_BY_CODE'",
    "'OWN_PAGE_OF_A_PAST_EDITION'", 'if o.captured_at < n.captured_at then return null', "return 'LIVE_FROM_NEWER_COPY'"].map(at)
  expect(order).toEqual([...order].sort((a, b) => a - b))
  expect(FN).toContain('stable security definer'); expect(FN).not.toMatch(/\b(insert|update|delete)\b/i)
})

test('one call of the English route changes, the entry route keeps its guard, and nothing else is written', () => {
  expect(CODE.match(/create (or replace )?function/g)).toHaveLength(1); expect(CODE).toContain('is not found exactly once'); expect(CODE).not.toContain('admit_now_entry_replace_v1')
  expect(CODE.match(/insert into [a-z_.]+/g)).toEqual(['insert into pipeline.component_register']); expect(CODE).not.toMatch(/\b(drop|delete|truncate|update [a-z]+\.)/i); expect(MIG).not.toMatch(/https?:\/\//)
  expect(CODE).toMatch(/revoke all on function security\.admit_now_replace_guard_v2\(uuid, uuid, uuid\) from public, anon, authenticated, service_role;/)
})
