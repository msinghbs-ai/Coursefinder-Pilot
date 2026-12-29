// Guards: CF-247 s2289 Layer4-DelegatedDecision, course links part (COORD-S1 releases 336, 340 section 1, 377 section 4, 379, 476 section 3). Source contract on the migration (no database).
// The rolled-back database proof is supabase/tests/s2289_delegated_course_links.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2289_'))}`, 'utf8')
const fn = (n) => { const a = M.indexOf(`create or replace function security.${n}(`); return M.slice(a, M.indexOf('$function$;', a)) }
const D = fn('delegated_course_link_decide_v1'), R = fn('delegated_course_link_reverse_v1'), P = fn('delegated_course_link_copy_problem_v1')

test('the frame of s2212: service role, the switch, the limit, one university, the rule, a reason and the delegation; a lock or a claim of a person refuses', () => {
  for (const s of ["coalesce(auth.role(), '') <> 'service_role'", "'layer4.delegated_decision_on'", "'layer4.delegated_decision_max'", 'one call decides items of one university', 'rule number 1 to 5', 'give a reason and the delegation', 'REFUSED: CLAIMED', 'REFUSED: MANUAL_LOCK', 'REFUSED: ITEM_NOT_WAITING']) expect(D).toContain(s)
  for (const s of ["coalesce(auth.role(), '') <> 'service_role'", "'layer4.delegated_decision_on'", 'REFUSED: ALREADY_REVERSED', 'REFUSED: STALE', 'REFUSED: MANUAL_LOCK']) expect(R).toContain(s)
})

test('the copy: held, own site, the newest at its address, its quote on it; the own code and no other by the one identity function', () => {
  for (const s of ['security.delegated_quote_problem_v1', 'COPY_NOT_THE_NEWEST_AT_ITS_ADDRESS', "o.outcome is distinct from 'matched' or o.step is distinct from 1 or o.course_id is distinct from p_course", 'QUOTE_DOES_NOT_PRINT_THE_OWN_CODE', 'COPY_PRINTS_THE_OWN_CODE']) expect(P).toContain(s)
  expect(D.indexOf('delegated_course_link_copy_problem_v1')).toBeLessThan(D.indexOf('layer4_course_link_apply_impl'))
})

test('accept and replace use the reviewer\'s own writer after every refusal; clear chooses no page; keep changes no link', () => {
  for (const s of ['REFUSED: COURSE_HELD', 'REFUSED: DOMESTIC_PAGE', 'REFUSED: PAGE_REFUSED', 'REFUSED: COPY_NOT_OF_THE_PROPOSED_PAGE', 'REFUSED: COPY_NOT_OF_THE_PRESENT_PAGE']) { expect(D).toContain(s); expect(D.indexOf(s)).toBeLessThan(D.indexOf('security.layer4_course_link_apply_impl(')) }
  expect(D.match(/insert into catalogue\./g)).toBeNull(); expect(D).toContain("if p_action = 'keep' then v_act := 'reject'; v_status := 'rejected';")
})

test('the not-open item (release 483 section 4): the words and copy of the item itself, the outcome only, one receipt and one reverse', () => {
  const N = fn('delegated_not_international_decide_v1'), V = fn('delegated_not_international_reverse_v1')
  for (const s of ['REFUSED: NOT_THE_WORDS_OF_THE_ITEM', 'e.content_hash = t.content_hash', 'REFUSED: ITEM_NOT_WAITING', "'layer4.delegated_decision_on'", 'one call decides items of one university', "'live_values_against', v_conf"]) expect(N).toContain(s)
  expect(V).toContain('REFUSED: STALE'); expect(N + V).not.toMatch(/insert into catalogue|update catalogue/)
})

test('only the item and the link: no fee, start, score or entry table is written; nothing is deleted', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/course_fees|course_intakes|course_english|course_entry|\bdelete\s+from\b|\btruncate\b|\bdrop\b|create\s+temp/i)
  expect(code).not.toMatch(/https?:\/\/|\.edu\b|\b\d{6}[A-Z]\b/)
})

test('the actor is one register row, no login and no role; every function is the service role\'s only', () => {
  expect(M).toContain("'layer4.delegated_actor'"); expect(D).toContain('DELEGATED_ACTOR_INVALID'); expect(M.slice(M.indexOf('do $post$'))).toContain('auth.users')
  expect(M).toMatch(/from public, anon, authenticated;/); expect(M).toMatch(/^-- Replaces: nothing$/m); expect(M).toMatch(/^-- Retires: nothing$/m)
})
