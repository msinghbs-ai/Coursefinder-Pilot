// Guards: CF-247 s1416 (PC-20261130-WEEKEND-24X7-DELIVERY; S3-Scholarship referral W24-B02): a printed range never proves a scholarship value. security.gdam_scholarship_admit_v1 reads its quote through security.gdam_value_unranged_v1 for the fixed-amount, percentage and full-tuition checks, and a value printed only as a range end holds with HELD:VALUE_RANGE; single values, "up to" maxima and discrete lists are unchanged; one md5-guarded exact-text edit of S2-Build's own function and nothing else
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261206041000_cf247_s1416_gdam_scholarship_value_range_guard.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

// The helper's two patterns, rebuilt here from the migration text and applied in JavaScript (same regex syntax for these patterns).
function patterns() {
  const lits = [...code.matchAll(/'((?:\\m|\||\(\?:A|\[0-9\])[^']*)'/g)].map((x) => x[1])
  const pct = lits.filter((s) => s.includes('per\\s?cent')).join('')
  const amt = lits.filter((s) => s.includes('AUD\\s?') && !s.includes('per\\s?cent') && s.includes('[0-9]')).join('')
  const js = (s) => new RegExp(s.replace(/\\m/g, '\\b').replace(/\\M/g, '\\b'), 'gi')
  return [js(pct), js(amt)]
}
const unranged = (q) => { const [p, a] = patterns(); return q.replace(p, ' ').replace(a, ' ') }

test('one md5-guarded edit of the live admitter, four exact edit points, nothing else', () => {
  expect(code).toContain("if md5(d) <> 'd6cc04f74a90e88be77d0f417e3da40c' then raise exception 'CF-247 s1416: gdam_scholarship_admit_v1 is not the live definition")
  expect(code).toContain("raise exception 'CF-247 s1416: edit point % not found exactly once', i;")
  expect((code.match(/pg_get_functiondef\('security\.[a-z0-9_]+\(/g) || []).every((s) => s.includes('gdam_scholarship_admit_v1'))).toBe(true)
  expect((code.match(/create or replace function/gi) || []).length).toBe(1)
  expect(code).toContain('create or replace function security.gdam_value_unranged_v1(p_quote text)')
  expect(code).not.toMatch(/alter table|create table|cron\.|drop |delete from|update |insert into/i)
  expect(m).toMatch(/^-- Replaces: nothing/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
  expect(code).toContain('revoke all on function security.gdam_value_unranged_v1(text) from public, anon, authenticated;')
})

test('every value check reads the unranged quote, and a range end holds with its own reason', () => {
  expect(code).toContain("$o$regexp_matches(replace(security.gdam_value_unranged_v1(q_val), ',', ''),$o$")
  expect(code).toContain("$o$regexp_matches(security.gdam_value_unranged_v1(q_val), '([0-9]+(\\.[0-9]+)?)\\s?(%|per cent|percent)'$o$")
  expect(code).toContain("$o$k_val := security.gdam_value_unranged_v1(q_val) ~* '(full|100\\s?%|100 per cent)\\s+(tuition|course fees?)';$o$")
  expect(code).toContain("'HELD:VALUE_RANGE: the stated value is printed only as one end of a range; a range is not a value the award gives (a person decides)'")
  expect(code).toContain("else 'HELD:VALUE_NOT_IN_QUOTE: the stated value is not printed in its proved quote' end); end if;")
  expect(code).toContain("<> 4 then raise exception 'post-check: the value checks do not all read the unranged quote'")
})

test('ranges are blanked; single values, up-to maxima and discrete lists are kept', () => {
  const blank = [
    'A tuition fee reduction of 10–50% for international students',
    'between 10 and 50 per cent of tuition',
    'a 10% to 20% reduction',
    'AUD 2,000 - 5,000 per year',
    'between $2,000 and $5,000',
    '50–100% tuition',
  ]
  for (const q of blank) expect(unranged(q)).not.toMatch(/[0-9]{2,}\s?(%|per cent)|\$\s?[0-9]|AUD\s?[0-9]/i)
  const keep = [
    '25% tuition fee reduction',
    'up to AUD5,000 for international diploma students',
    'scholarships of 20% and 30% of tuition',
    '$5,000 and $10,000 awards',
    '$10,000 per year for 3 years, 50% off',
    'AUD12,000 in total over six semesters',
    '2026-2027 intake: 30% off',
  ]
  for (const q of keep) expect(unranged(q)).toBe(q)
})
