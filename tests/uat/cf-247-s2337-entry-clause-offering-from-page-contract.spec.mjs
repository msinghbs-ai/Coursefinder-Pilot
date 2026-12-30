// Guards: CF-247 s2337 EntryClause-OfferingFromPage (COORD-S1 release 554 section 4): a page's own words prove that its course is open to international students; online only comes from signed delivery rows or our own record.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2337_entry_clause_offering_from_page.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217230970_cf247_s2337_entry_clause_offering_from_page.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const fn = (name) => { const i = body.indexOf(`create function ${name}(`); expect(i, name).toBeGreaterThan(-1); return body.slice(i, body.indexOf('$function$;', i)) }
const words = fn('security.page_offer_words_v1'), online = fn('security.course_online_only_v1')
const edit = body.slice(body.indexOf('do $edit$'), body.indexOf('end $edit$;'))

test('header; only a rule key is added, no rule row; nothing dropped, deleted, temporary or scheduled; no consumer function', () => {
  expect(sql).toMatch(/^-- Replaces: security\.course_entry_clause_submit_v1 \(five exact replacements/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  const top = body.replace(/\$function\$[\s\S]*?\$function\$/g, '')
  expect(top).not.toMatch(/\bdelete\s+from\b|\bdrop\s+|\btruncate\b|cron\.(schedule|unschedule|alter_job)|insert into pipeline\.reader_rules\b/i)
  expect(body).not.toMatch(/create\s+temp|https?:\/\/|\b\d{6}[A-Z]\b|create\s+(or\s+replace\s+)?function\s+(public|api)\./i)
  expect(body).not.toMatch(/\b(University|Perth|Western Australia|Sydney)\b/)
})

test('the offering words: the university\'s own rule, closed by not_offered words, on a signed reading of the copy\'s own bytes; a wrong pattern opens nothing', () => {
  expect(words).toContain("security.reader_rule_v1(p_provider, 'aer', 'international_offer_patterns', null)")
  const closed = words.indexOf('security.page_audience_outcome_v1(p_provider, p_evidence) is not null then return null'), read = words.indexOf('regexp_match(v_text')
  expect(closed).toBeGreaterThan(-1); expect(read).toBeGreaterThan(closed)
  expect(words).toContain('e.content_hash = r.evidence_sha256'); expect(words).toContain('i.fenced'); expect(words).toContain('pipeline.reader_build_confirmations')
  expect(words).toContain('exception when others then return null;')
})

test('online only: every signed delivery row says online, or our own record does; the loose words are gone', () => {
  expect(online).toContain("bool_and(d.v = 'online')"); expect(online).toContain("x#>>'{checks,quote_on_page}' = 'true'"); expect(online).toContain("c.delivery_mode = 'online'")
  expect(online).not.toContain("output->'delivery'")
  expect(edit).toContain('v_online_only := security.course_online_only_v1(c.id, array[e.id, v_bound_ev]);')
})

test('the writer asks for the words only when no row proves the offering; preview and row name them; each place is found once', () => {
  expect(edit).toContain('if not v_intl then'); expect(edit).toContain("'offer_words', v_words"); expect(edit).toContain('<> 1 then raise exception')
  expect(body).toMatch(/revoke all on function security\.page_offer_words_v1\(uuid, uuid\), security\.course_online_only_v1\(uuid, uuid\[\]\) from public, anon, authenticated;/)
})
