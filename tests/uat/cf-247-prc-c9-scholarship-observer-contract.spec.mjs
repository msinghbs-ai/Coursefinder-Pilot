// Guards: CF-247 PR-C C9 (COORD-20261209-026; PR-C approved by name 9 Dec 2026 17:45; expansion finding B4): the scholarships observer names the award by title or a heading, compares a row with no year without one, and lets an "up to" maximum agree only with a reviewed maximum; range wording is a rule and no range row reads no amount.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const m = fs.readFileSync('supabase/migrations/20261214030500_cf247_prc_c9_scholarship_observer.sql', 'utf8')
const news = m.split('$n$').filter((_, i) => i % 2 === 1).join('\n')

test('the live body is checked; two keys are registered without values', () => {
  expect(m).toContain("'b5b33cd16fdfef3b8a613e767ae4032b'")
  expect(m).toContain("('all', 'scholarship_maximum_patterns'")
  expect(m).toContain("('all', 'scholarship_range_patterns'")
  expect(m).not.toMatch(/insert into pipeline\.reader_rules\b/i)
})

test('title or heading names the award; a row with no year needs no edition', () => {
  expect(news).toContain("where lower(btrim(h->>'text')) = lower(btrim(c.expected->>'award_name'))")
  expect(news).toContain("if c.expected->>'academic_year' is not null and (cardinality(editions) is distinct from 1")
  expect(news).toContain("'academic_year',case when c.expected->>'academic_year' is not null then editions[1]::int end")
})

test('like with like: a maximum only with a maximum; ranges never; no wording in the new code', () => {
  expect(news).toContain("v_max <> coalesce((c.expected->>'is_maximum')::boolean,false)")
  expect(news).toContain('if v_rangerx is null or line ~* v_rangerx')
  expect(news).toContain("'is_maximum',v_max);")
  expect(news).not.toMatch(/up to\||maximum\||between \.\+ and/)
})
