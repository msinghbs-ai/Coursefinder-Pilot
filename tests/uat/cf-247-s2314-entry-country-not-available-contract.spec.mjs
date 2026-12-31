// Guards: CF-247 s2314 EntryResolve-CountryNotAvailable (COORD-S1 release 503 section 5): an accepted country decision is the first thing the v3 entry answer asks; nothing else of the answer changes.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const NAME = fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2314_entry_country_not_available.sql'))
const MIG = fs.readFileSync('supabase/migrations/' + NAME, 'utf8')
const CODE = MIG.replace(/^--.*$/gm, '')

test('one step is added before the course override, and only accepted decisions for the asked country count', () => {
  expect(CODE).toContain("i.status = 'accepted'")
  expect(CODE).toContain("s.scope = 'country' and n.iso_alpha2 = v_cc")
  expect(CODE).toContain("'outcome', 'not_available', 'rows', '[]'::jsonb")
  expect(CODE).toContain("coalesce(cardinality(s.level_codes), 0) = 0 or upper(l.short_code) = any (s.level_codes)")  // words for some levels never close every level
  expect(CODE).toContain("s.quote), '| '), s.words)")  // the whole row, else the statement alone
  expect(CODE.indexOf('if v_closed is not null then return v_closed; end if;')).toBeLessThan(CODE.lastIndexOf('-- 1 an explicit course override'))
  // website_v3_course keeps v2's answer where both carry step 5
  expect(CODE).toContain("'step', 1, 'rule', 'country_not_available'")
})

test('the function is checked before and after, and nothing else is changed, written or named', () => {
  expect((CODE.match(/is not found exactly once/g) || []).length).toBe(2)
  expect(CODE).toMatch(/pre-flight[\s\S]*read-back/)
  expect(MIG.replace(/^\s*--.*$/gm, '')).not.toMatch(/insert into|update pipeline|create table|website_v[23]|zoho_v[23]|entry_resolve_v1/)
  expect(CODE).not.toMatch(/https?:|federation|india|nepal|\b\d{6}[A-Z]\b/i)
  expect(MIG).toContain('-- Replaces: security.entry_resolve_v3(uuid,text)')
})
