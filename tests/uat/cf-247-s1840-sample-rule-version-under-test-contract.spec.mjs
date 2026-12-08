// Guards: CF-247 s1840 (COORD-20261208-459): the qualification sample check reads the fees reader rules of the mapping version under test (provider row, that version's rules block, global row), the same rules and precedence admission applies once the version is active, by guarded edits.
// CF-247 s1840. supabase/migrations/20261213290700_cf247_s1840_sample_rule_reads_version_under_test.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const FILE = fs.readdirSync('supabase/migrations').find((f) => /_cf247_s1840_sample_rule_reads_version_under_test\.sql$/.test(f))
const M = fs.readFileSync(`supabase/migrations/${FILE}`, 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('guarded edits on the live bodies; nothing dropped or deleted; the old check is retired', () => {
  expect(M).toMatch(/^-- Replaces: security\.mapping_sample_row_rule_v1/m)
  expect(M).toMatch(/^-- Retires: security\.mapping_sample_row_rule_v1/m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  for (const md5 of ['bde4348c1cc786cadd1c175c7d0b2d0c', '19d33f1d8c905fd76dab881ef255878b', 'ba22db6850074bd23d700fc78b1755f8']) expect(body).toContain(`<> '${md5}' then`)
  expect(body).toContain("'retiring', 'security.mapping_sample_row_rule_v2'")
})

test('one rule, one reading: the version under test in place of the active mapping, same precedence', () => {
  expect(body).toContain('create or replace function security.reader_rule_in_mapping_v1(p_provider uuid, p_mapping jsonb, p_field text, p_key text, p_default jsonb default null)')
  expect(body).toContain('select case when p_mapping is null then security.reader_rule_v1(p_provider, p_field, p_key, p_default)')
  expect(body).toMatch(/r\.scope = 'provider'[\s\S]*p_mapping -> 'rules' -> p_field -> p_key[\s\S]*r\.scope = 'global'/)
  expect(body).toContain("v_new text := $a$security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'fees', $a$;")
  expect(body).toContain("'year_disclaimer_patterns'")
})

test('qualification and the requalification fingerprint use the new check with the version\'s own mapping', () => {
  expect(body).toContain("security.mapping_sample_row_rule_v2(p_provider, p_job, v_year, r->'sample', r->'sample_page_ids', v.mapping)")
  expect(body).toContain("pg_get_functiondef('security.mapping_sample_row_rule_v2(uuid,uuid,integer,jsonb,jsonb,jsonb)'::regprocedure)")
  expect(body).toContain("a caller of mapping_sample_row_rule_v1 is left")
})
