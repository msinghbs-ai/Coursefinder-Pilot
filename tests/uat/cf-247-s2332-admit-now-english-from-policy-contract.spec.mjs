// Guards: CF-247 s2332 AdmitNow-EnglishFromPolicy (COORD-S1 release 549): English for named courses whose own page prints none, from the policy copy the switched-on block names, by the block's exact rule, each score proved by its own quote.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2332_admit_now_english_from_policy.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2332_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const quote = bodyOf('english_policy_quote_proof_v1'), proofs = bodyOf('admit_now_english_policy_proofs_v1'), route = bodyOf('admit_now_english_from_policy_v1')
const edits = [...sql.slice(sql.indexOf('do $edit$'), sql.indexOf('end $edit$;')).matchAll(/\(\d, \$a\$([\s\S]*?)\$a\$,\s*\$b\$([\s\S]*?)\$b\$\)/g)]
const dbTest = fs.readFileSync('supabase/tests/s2332_admit_now_english_from_policy.sql', 'utf8')

test('exact replacements on the live definitions; nothing dropped, scheduled or set', () => {
  for (const m of ['2c4debd151f4dd7a57b3d09b586ae08e', '31aa6b8d5b0da5f724bbdb37f754084c', 'f7f1bf32fdb1f9f0beaa7e84ef1d92b7', '932673bc3ffbb7d7adc2b26d7f2d6339']) expect(sql).toContain(m)
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)/i)
  expect(sql).toMatch(/^-- Replaces: security\.admit_now_english_v1 /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect([...new Set([...code.matchAll(/\b(?:insert\s+into|update)\s+((?:pipeline|catalogue|ref|search|api)\.\w+)/gi)].map((m) => m[1]))]).toEqual(['pipeline.component_register'])
  expect(edits).toHaveLength(7); expect(code).toContain('is not found exactly once')
})

test('a preview unless asked to write; only the service role may call it', () => {
  expect(code).toMatch(/admit_now_english_from_policy_v1\(p_courses uuid\[\], p_reason text, p_preview boolean default true\)/)
  for (const b of [proofs, route]) expect(b).toContain("coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'")
  expect(code).toMatch(/revoke all on function [\s\S]*admit_now_english_from_policy_v1\(uuid\[\], text, boolean\) from public, anon, authenticated/)
})

test("the writer is today's: every new word in it hangs on the new caller", () => {
  expect(route).toContain('security.admit_now_english_v1(p_courses, p_reason, p_preview)'); expect(route.match(/set_config\('cf\.admit_now_english_from'/g)).toHaveLength(2)
  for (const [, a, b] of edits) { expect(b).toContain('v_policy'); expect(b).not.toBe(a) }
  for (const [, a, b] of edits.slice(2)) for (const w of a.match(/'(?:d74:|Admit now, from the course''s own page \(s2294\)|COORD-S1 release 476[^']*)'/g) ?? []) expect(b).toContain(`else ${w}`)
  expect(edits[1][2]).toContain('security.admit_now_english_proofs_v1(array[v_course]) where not v_policy')
})

test("the course's own page comes first, by the first fill's own checks", () => {
  expect(proofs).toContain('from security.admit_now_english_proofs_v1(array[c.id])'); expect(proofs).toContain("o.reason is distinct from 'NO_ENGLISH_ON_PAGE'")
  expect(proofs.indexOf("'OWN_PAGE_PRINTS_A_SCORE'")).toBeLessThan(proofs.indexOf("b->'rules'"))
  expect(proofs).toContain('from ref.english_tests z cross join lateral')  // the test names come from the reference table
})

test('one exact rule of the block; a study level alone never admits', () => {
  for (const w of ['NO_RULE_NAMES_THE_COURSE', 'RULE_NOT_EXACT', 'RULES_TIE', 'COURSE_LIST_DIFFERS', 'TITLE_NOT_UNIQUE', 'LEVEL_NOT_IN_BLOCK', 'NOT_OFFERED', 'NO_POLICY_BLOCK']) expect(proofs).toContain(`'${w}'`)
  expect(proofs).toContain("security.d74_active_mapping_v1(o.provider_id, 'english')")
  expect(proofs).toContain("- 'course_codes' - 'study_levels', null, r.canonical_title)")
  expect(proofs).not.toMatch(/english_level_apply|provider_english_apply|english_policy_in_force/)
})

test('the score stands in a quote that names its one test, with every number accounted for', () => {
  for (const w of ['QUOTE_NOT_GIVEN', 'QUOTE_NOT_ON_COPY', 'QUOTE_PIECE_NOT_UNIQUE', 'QUOTE_SCORE_NOT_AFTER_LABEL', 'QUOTE_NAMES_NO_TEST', 'QUOTE_NAMES_ANOTHER_TEST', 'QUOTE_SCORE_NOT_READ', 'QUOTE_DISAGREES']) expect(quote).toContain(`'${w}'`)
  expect(quote).toContain("'english', 'observation_minimum_patterns'")  // the wording for "in each band" is a reader rule
  expect(bodyOf('english_test_name_words_v1')).toContain("'english', 'test_name_words', '[]'::jsonb")
  for (const w of ['FOUR_PARTS_NOT_GIVEN', 'SCORE_WITHDRAWN_BEFORE', 'POLICY_COPY_OTHER_BYTES', 'POLICY_COPY_NOT_OWN_HOST', 'POLICY_NEWER_COPY_DIFFERS', 'IELTS_NOT_PROVED']) expect(proofs).toContain(`'${w}'`)
})

test('no university, country, address or score in the engine', () => {
  expect(code).not.toMatch(/https?:\/\/|\buniversity of\b|\bcricos\b|\baustralia/i)
})

test('the database proof writes, reads both feeds back, takes back, and refuses by name', () => {
  for (const w of ['(A)', '(B)', '(C)', '(D)', '(E)', '(F)', 'SCORE_WITHDRAWN_BEFORE', 'POLICY_NEWER_COPY_DIFFERS', 'OWN_PAGE_PRINTS_A_SCORE', 'CONSUMER_MISMATCH', 'zoho_v3_course']) expect(dbTest).toContain(w)
  expect(dbTest).toMatch(/raise exception 'CF-DBTEST-PASSED s2332: /); expect(dbTest).not.toMatch(/create\s+temp/i)
})
