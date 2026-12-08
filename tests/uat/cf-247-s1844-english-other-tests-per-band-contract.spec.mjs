// Guards: CF-247 s1844 (S1ENG-20261208-057 E1 part two, COORD-20261208-465): PTE, TOEFL iBT and OET minimums are read band by band from the page's own words, proved by D74 with the same checks as IELTS and the test's score range (reader rules), never collapsed, and written one row per course and test with a receipt, only for the tests the provider's english.tests names.
// CF-247 s1844. supabase/migrations/20261213292100_cf247_s1844_english_other_tests_per_band.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const FILE = fs.readdirSync('supabase/migrations').find((f) => /_cf247_s1844_english_other_tests_per_band\.sql$/.test(f))
const M = fs.readFileSync(`supabase/migrations/${FILE}`, 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('guarded edit; nothing dropped or deleted; housekeeping lines and the register fix', () => {
  expect(M).toMatch(/^-- Replaces: security\.d74_english_batch_v1/m)
  expect(M).toMatch(/^-- Retires: security\.d74_english_on_filled_v1/m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("<> '1c9d6b9f29f17d5d5dca575edf69e50c' then")
  expect(body).toContain("set status = 'retiring', replaced_by = 'security.d74_english_on_filled_v2'")
})

test('the reader takes a band only from words naming it, or a rule for every band; OET needs no overall', () => {
  expect(body).toContain('create or replace function security.english_test_named_block_v1(p_text text, p_test text)')
  expect(body).toContain("if (select count(*) from jsonb_object_keys(vals)) = 4 and (overall is not null or upper(p_test) = 'OET') then")
  expect(body).toContain("'(?:preparation|course|centre|test centre|Essentials|Core|Home)")
  expect(body).toContain("s1844 read-back: a preparation course was read as a requirement")
})

test('the score ranges are reader rules and the proof holds out-of-range scores and differing bands under lowest_only', () => {
  for (const k of ['pte_range', 'toefl_ibt_range', 'toefl_ibt_band_range', 'oet_range']) expect(body).toContain(`('english', '${k}'`)
  expect(body).toContain("then 'TEST_SCORE_OUT_OF_RANGE'")
  expect(body).toContain("when cfg.band_detail = 'lowest_only' and (select count(distinct c.v::numeric) from jsonb_each_text(e.comps) c(k, v)) > 1 then 'TEST_BANDS_DIFFER'")
  expect(body).toContain('where t.code = any (cfg.tests)')
})

test('one row per course and test, written with a receipt; the IELTS batch runs it when no IELTS row is pending', () => {
  expect(body).toContain('insert into catalogue.course_english_requirements (course_id, english_test_id, overall_score, component_scores')
  expect(body).toContain("'write', v_write")
  expect(body).toContain("values ('english', p_provider, item.course_id, batch, array[row_id], row_id, 'in_place', before, item.evidence_id, item.quote)")
  expect(body).toContain('if selected is null then return security.d74_english_test_batch_v1(p_provider,p_job,p_year,p_limit); end if;')
})
