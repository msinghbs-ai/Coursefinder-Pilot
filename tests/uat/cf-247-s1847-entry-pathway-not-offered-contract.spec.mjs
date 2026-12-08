// Guards: CF-247 s1847 (COORD-20261208-472 item 3, S1ENG-20261208-057 E7): a university's own statement that a pathway is not offered to students from a country is recorded, scoped to the country and study levels, active only under the s1803 rules plus the country named in the quote, and read per course as "Not offered to students from <country>" with its quote and source.
// CF-247 s1847. supabase/migrations/20261213292700_cf247_s1847_entry_pathway_not_offered.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const FILE = fs.readdirSync('supabase/migrations').find((f) => /_cf247_s1847_entry_pathway_not_offered\.sql$/.test(f))
const M = fs.readFileSync(`supabase/migrations/${FILE}`, 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('a new table beside s1803; nothing dropped or deleted; housekeeping lines', () => {
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain('create table if not exists catalogue.provider_entry_scope_statements')
  expect(body).toContain("comment on table catalogue.provider_entry_scope_statements is")
  expect(body).toContain("check (kind in ('pathway_not_offered'))")
})

test('active only under the s1803 rules (settings) plus the country named in the quote; superseded, never deleted', () => {
  for (const s of ['aer.statement_rule_own_page_on', 'aer.statement_rule_quote_on', 'aer.statement_rule_words_on', 'aer.pathway_statement_words']) expect(body).toContain(`'${s}'`)
  expect(body).toContain("then v_why := v_why || 'country_not_named'::text")
  expect(body).toContain("set status = 'superseded'")
})

test('read per course at its study level, labelled with the country; Federation India and Nepal recorded', () => {
  expect(body).toContain("'label', 'Not offered to students from ' || co.name")
  expect(body).toContain('sl.code = any (s.level_codes)')
  expect(body).toContain("array['diploma', 'advanced_diploma']")
  expect(body).toContain("('IN', 'COUNTRY: India | Higher Education Diploma Entry: Diploma pathway is not available.')")
  expect(body).toContain("s1847 read-back: a course at another level reads the statement")
})
