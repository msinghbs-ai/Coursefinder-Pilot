// Guards: CF-247 s2395 CaseTest-PolicySource (engine test 6): a policy setting is tested on its own printed sentence, and an own page that is no course's page can be the page that must stay empty; no writer changes
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'

const sql = readFileSync('supabase/migrations/20261217231112_cf247_s2395_casetest_policy_source.sql', 'utf8').replace(/^\s*--.*$/gm, '')
const empty = sql.slice(sql.indexOf('function security.case_empty_page_in_scope_v1'), sql.indexOf('comment on function security.case_empty_page_in_scope_v1'))
const policy = sql.slice(sql.indexOf('function security.case_english_policy_proof_v1'), sql.indexOf('comment on function security.case_english_policy_proof_v1'))

test('four places of the live definition, each once, and nothing else', () => {
  expect(sql).toContain("is distinct from 'dbac6671d7ed80c8e51b7978dcfa27ac'")
  expect(sql).toContain('is not found exactly once')
  expect(sql).toContain('more than the four places changed')
})

test('the wider scope is for must-stay-empty cases only, and never for a course\'s page', () => {
  expect(sql).toContain('(c.must_be_empty and security.case_empty_page_in_scope_v1(p_provider, m, c.evidence_id))')
  for (const part of ['g.evidence_id = p_evidence', "l.link_type in ('official_course', 'official')", 'security.course_identity_v2(p_provider, p_evidence)', "is distinct from 'own'"]) expect(empty).toContain(part)
  expect(empty).toContain('return false;')
})

test('the policy helps only a page that prints no score, with the right course, numbers, sentence, year, audience and newest copy', () => {
  expect(sql).toContain("if o -> 'ielts' = 'null'::jsonb then v_pol := security.case_english_policy_proof_v1")
  for (const why of ["overall differs", 'minimum band differs', 'does not print these numbers', 'has other bytes than the setting states', "own international page", "does not state the policy''s year", 'does not state for whom the policy is',
    'the newest copy of the policy page is not read', 'the sentence is not on the policy copy']) expect(policy).toContain(why)
  expect(policy).toContain('security.english_policy_rule_v1(b, v_course)')
})

test('nothing is written, dropped or opened', () => {
  expect(sql).not.toMatch(/\b(drop|truncate|delete from|insert into|update\s+\w+\.\w+\s+set|cron\.)\b/i)
  expect(sql.match(/from public, anon, authenticated;/g)).toHaveLength(2)
})
