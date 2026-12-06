// Guards: CF-247 s1755 (COORD-20261207-330): the mapping build mines dated intakes from a start-date label followed by printed dates of the edition (one label-anchored pattern per position, at most mapping.intake_block_max_dates), and D74 accepts the short month form only when the quote prints the day, month and year
// CF-247 s1755. supabase/migrations/20261213164100_cf247_s1755_intake_start_block.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213164100_cf247_s1755_intake_start_block.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1755/s1755-tests.sql', 'utf8')
const MONTHS = 'January|February|March|April|May|June|July|August|September|October|November|December'

test('the block miner needs proof on distinct courses and writes label-anchored dated patterns', () => {
  expect(M).toContain("having count(distinct course_id)>=min_courses")
  expect(M).toContain("security.pipeline_num_v1('mapping.intake_block_max_dates',4)")
  expect(M).toContain("security.mapping_build_regex_literal_v1(candidate.label)||'[:\\s]+'")
  expect(M).toContain("jsonb_build_object('kind','dated','re'")
  expect(M).toContain("security.mapping_fill_missing_v1(fragments,jsonb_build_object('patterns',jsonb_build_object('intakes',picked)))")
  expect(M).toContain("'mapping.intake_block_max_dates', 'Mapping build: dates read from one start-date block'")
})

test('the generated patterns read each date of a block once, with its label in the quote', () => {
  const pats = [1, 2].map((g) => 'next start date[:\\s]+' + `(?:[0-9]{1,2} (?:${MONTHS}) {year}\\s+)`.repeat(g - 1)
    + `(?<day>[0-9]{1,2}) (?<month>${MONTHS}) (?<year>{year})\\b`)
  const text = 'Duration\nNext Start Date\n01 March 2027\n19 July 2027\nClosing Date'
  const got = pats.flatMap((p) => [...text.matchAll(new RegExp(p.replaceAll('{year}', '2027'), 'gi'))].map((r) => [r.groups.day, r.groups.month, r[0].replace(/\s+/g, ' ')]))
  expect(got).toEqual([['01', 'March', 'Next Start Date 01 March 2027'], ['19', 'July', 'Next Start Date 01 March 2027 19 July 2027']])
  expect([...'Next Start Date\n01 March 2028'.matchAll(new RegExp(pats[0].replaceAll('{year}', '2027'), 'gi'))]).toHaveLength(0)
})

test('the short month form is added beside the existing forms, pre-checked; nothing dropped', () => {
  expect(M).toContain("not like '67fbecaa%'")
  expect(M).toContain("not like 'ec5a3f78%'")
  expect(M).toContain("to_char(r.read_date,'FMDD Mon YYYY')")
  expect(M).toContain("to_char(r.read_date,'DD Mon YYYY')")
  const code = M.replace(/\$(function|pre|p|o|n)\$[\s\S]*?\$\1\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
  expect(CASES).toMatch(/^-- CF-247 s1755 executed cases\. Runs only inside a rolled-back rehearsal/)
})
