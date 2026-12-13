// Guards: Skip needless English proofs (Platform Admin approval by name, 11 Dec 2026 18:40 AEDT, RULE 0.1: "prove other English tests only on pages that name one"; the provider's, else global, reader rules mention_patterns_<test> decide, never code)
// CF-247 s1898. supabase/migrations/20261215080000_cf247_s1898_english_tests_proof_only_named.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261215080000_cf247_s1898_english_tests_proof_only_named.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')

test('the live body is md5-guarded and edited in place, each edit found once, with the approval quoted', () => {
  const s = sql()
  expect(s).toContain("'security.d74_proof_kind_pages_v1(uuid,uuid,text,integer)'::regprocedure) <> 'bbaff76ae15cc220d2d83c2b83dbcce7'")
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 18:40 AEDT')
  expect(s).toContain('"Skip needless English proofs"')
  expect(s).toContain('is not found exactly once (% time(s))')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function)|truncate)\b/i)
  expect(s).not.toMatch(/https?:\/\//)                                            // RULE 0.5
  expect(s).not.toMatch(/cron\.|website_v2_|zoho_edge_/i)                          // G1, G3
})

test('the patterns are reader rule rows of every other test, the provider row first; none set means every page as before', () => {
  const s = sql()
  expect(s).toContain("security.reader_rule_v1(p_provider, 'english', k.rule_key, null) v")   // provider row, else country, else global
  expect(s).toContain("where k.field = 'english' and k.rule_key like 'mention\\_patterns\\_%' and k.rule_key <> 'mention_patterns_ielts'")
  expect(s).toContain("security.reader_rule_regex_v1(coalesce(jsonb_agg(to_jsonb(t.x) order by k.rule_key, t.o), '[]'::jsonb), 'alternation')")
  // no test name or pattern is written into the reader: the self-test sentences are the only test words, outside any function
  const fn = s.slice(s.indexOf('create or replace function security.d74_other_test_mention_rx_v1'), s.indexOf('comment on function security.d74_other_test_mention_rx_v1'))
  expect(fn).not.toMatch(/PTE|TOEFL|OET|Cambridge|CELPIP/)
})

test('only English test pages are filtered, by the stored page text of that copy; an IELTS-only page gets one English proof, a PTE page both', () => {
  const s = sql()
  expect(s).toContain("m as materialized (select case when p_kind = 'english_tests' then security.d74_other_test_mention_rx_v1(p_provider) end rx)")
  expect(s).toContain("and (p_kind <> 'english_tests' or m.rx is null")
  expect(s).toContain("where t.evidence_id = pg.evidence_id and t.evidence_sha256 = pg.sha and t.route = 'page_text_v1' and t.status = 'ok'")
  expect(s).toContain("and (t.output->>'text') ~* m.rx))")
  expect(s).toContain("if 'Minimum IELTS Academic overall 6.5 with no band below 6.0' ~* v_rx then")
  expect(s).toContain("if not ('IELTS Academic 6.5 overall, or PTE Academic 58 overall' ~* v_rx) then")
})
