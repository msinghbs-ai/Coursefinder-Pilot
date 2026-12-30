// Guards: CF-247 s2339 Awards-CountryListByDecision (COORD-S1 release 559 section 2): a recorded decision on an award's countries has four answers and writes the record the website reads; country names are rows set by a call.
// Source contract on the migration (no database). The rolled-back database proofs are supabase/tests/s2339_award_country_answers.sql, s2339_award_country_refusals.sql and s2339_award_country_terms.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217230960_cf247_s2339_award_country_answers.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const fn = (name) => { const i = body.indexOf(`create function ${name}(`); expect(i, name).toBeGreaterThan(-1); return body.slice(i, body.indexOf('$function$;', i)) }
const decide = fn('security.award_country_decide_v1'), shown = fn('security.award_country_shown_v1'), back = fn('security.award_country_put_back_v1'), set = fn('security.nationality_terms_set_v1')
const edit = body.slice(body.indexOf('do $edit$'), body.indexOf('end $edit$;'))

test('header, checks of the live definitions, nothing dropped, deleted, temporary or scheduled by the file, no consumer function changed', () => {
  expect(sql).toMatch(/^-- Replaces: security\.delegated_scholarship_decide_v1 \(md5 80a2368b\)/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  for (const m of ['80a2368b8be97227ce3146b69a122d64', '94dc61461ce8e9748c0b5912b3f7a855', 'b6ca0ec53e461132e32388481028203c', '85de9660a1ebf6a89bd02860e07dc9cf']) expect(body).toContain(m)
  const top = body.replace(/\$function\$[\s\S]*?\$function\$/g, '')
  expect(top).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column|constraint)\b|\btruncate\b|cron\.(schedule|unschedule|alter_job)|runtime_settings/i)
  expect(top.match(/insert\s+into\s+\S+/gi)).toEqual(['insert into pipeline.component_register'])
  expect(body).not.toMatch(/create\s+temp/i)
  expect(body).not.toMatch(/create\s+(or\s+replace\s+)?function\s+(public|api)\./i)
})

test('no country, university, award, address, id or quoted phrase of a page stands in the file', () => {
  expect(body).not.toMatch(/https?:\/\//)
  expect(body).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
  expect(body).not.toMatch(/\b(Congo|Samoa|Sudan|Guinea|Korea|Kosovo|India|Nepal|China|Australia|University of)\b/)
  expect(body).not.toMatch(/insert into ref\.nationality_terms \(code, names, demonyms, region\) values \('/)
})

test('four answers; every list is printed by its quote, and every other country the quote prints is named', () => {
  expect(decide).toContain("v_answer not in ('list', 'no_limit', 'not_stated', 'round_over')")
  expect(decide).toContain("coalesce(nullif(btrim(p_item->>'answer'), ''), 'list')")
  expect(decide).toContain('REFUSED: QUOTE_DOES_NOT_NAME_COUNTRY')
  expect(decide).toContain('REFUSED: QUOTE_PRINTS_MORE_COUNTRIES')
  expect(decide).toContain('coalesce(security.delegated_quote_problem_v1(p_evidence, p_quote, s.provider_id), security.award_copy_problem_v1(p_evidence))')
  const copy = fn('security.award_copy_problem_v1')
  expect(copy).toContain('a.content_hash is distinct from e.content_hash'); expect(copy).toContain('i.fenced'); expect(copy).toContain('pipeline.reader_build_confirmations')
})

test('it writes the record the website reads, sets the read criteria aside and reads the website back; the reverse restores each', () => {
  expect(decide).toContain('insert into scholarship.nationality_readings (scholarship_id, codes, phrases, reader_version, read_at)')
  expect(decide).toContain("jsonb_build_object('ANY', p_quote)")
  expect(decide).toContain("set status = 'superseded'")
  expect(shown).toContain('public.website_v3_scholarship(s.stable_key)'); expect(shown).toContain('public.zoho_v3_scholarships_top('); expect(shown).toContain('REFUSED: CONSUMER_MISMATCH')
  expect(back).toContain("if b ? 'answer_v' then"); expect(back).toContain("set status = 'active'"); expect(back).toContain("b->'reading'"); expect(back).toContain('REFUSED: CHANGED_SINCE')
})

test('a closed round: only an award that is shown, not rolling, with no open round and no closing date ahead', () => {
  for (const w of ['NOT_SHOWN', 'CLOSING_DATE_AHEAD', 'ROLLING', 'OPEN_ROUND_ON_RECORD']) expect(decide).toContain(`'${w}`)
  expect(decide).toContain('security.scholarship_closed_v1(')
  // the platform's own hold keeps it off (S1-Acceptance, 31 December 05:18); the reverse releases it, and never over another hold
  expect(decide).toContain('insert into pipeline.scholarship_publication_holds (scholarship_id, reason, held_by)'); expect(decide).toContain("'hold', v_hold")
  expect(back).toContain("h.held_by <> 'delegated-decision'"); expect(back).toContain('update pipeline.scholarship_publication_holds')
})

test('a person\'s value stays; the readers leave a decided award alone; a preview is undone inside its item', () => {
  expect(decide).toContain("v_lock.set_by is not null then raise exception 'REFUSED: MANUAL_LOCK")
  expect(edit.match(/k\.field = ''nationalities''/g).length).toBe(2)
  expect(edit).toContain("raise exception 'PREVIEW' using errcode = '22023'"); expect(edit).toContain("'outcome', 'would_decide'")
  expect(edit).toContain('<> 2 then raise exception'); expect(edit).toContain('<> 1 then raise exception')
})

test('country names: all rows or none, a preview unless asked, a look-alike name refused in both directions, service only', () => {
  expect(set).toContain('p_preview boolean default true')
  expect(set).toContain("'STANDS_IN_ANOTHER_NAME'"); expect(set).toContain('(a.code = any (v_codes) or b.code = any (v_codes))')
  expect(set).toContain("if jsonb_array_length(v_bad) > 0 or p_preview then raise exception 'UNDO'")
  expect(body).toMatch(/revoke all on function security\.country_term_pattern_v1\(text\)[\s\S]*security\.nationality_terms_put_back_v1\(bigint, text, text\) from public, anon, authenticated;/)
  expect(body).toMatch(/has_function_privilege\('anon'/)
})
