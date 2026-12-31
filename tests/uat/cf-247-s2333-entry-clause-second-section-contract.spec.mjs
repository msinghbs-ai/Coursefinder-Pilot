// Guards: CF-247 s2333 Entry-ClauseSecondSection (COORD-S1 releases 554 and 555, section 4): a course page's second condition goes in with its entry requirement, in the same step, or neither goes in
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const file = readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2333_entry_clause_second_section.sql'))
const sql = readFileSync(`supabase/migrations/${file}`, 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')
const body = (name) => { const at = sql.indexOf(`create function security.${name}(`); expect(at, name).toBeGreaterThan(-1); return sql.slice(at, sql.indexOf('$function$;', at)) }

test('the sections are the university\'s own rule, and only the key ships, no value', () => {
  expect(sql).toContain("('aer', 'clause_second_sections',")
  expect(body('entry_second_sections_v1')).toContain("security.reader_rule_v1(p_provider, 'aer', 'clause_second_sections', null)")
  expect(code).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set_v1/)
})

test('an entry that cannot be read makes the whole value invalid, and only the two kinds with a place of their own in the feeds are taken', () => {
  const b = body('entry_second_sections_v1')
  expect(b).toContain('bool_and(shaped')
  expect(b).toContain("'subject_prerequisite portfolio_interview'")
  expect(body('entry_second_outcome_v1')).toContain("when 'invalid' then 'SECOND_SECTION_RULE_INVALID'")
})

test('the container finds the condition: the database cuts at headings, asks the same operation and takes only a signed answer of the confirmed build', () => {
  expect(body('entry_second_questions_v1')).toContain('security.untether_entry_clause_ref_v1(k.k')
  const b = body('entry_second_outcome_v1')
  for (const w of ["a.operation = 'entry_clause'", 'a.reader_build = v_build', "when v_loc is null then 'NO_SIGNED_READING'", "'SIGNED_READING_NOT_ON_COPY'", 'security.untether_entry_clause_shape_v1(a.answer)']) expect(b).toContain(w)
  expect(code).not.toContain('entry_clause_locate_v1')
})

test('every doubt holds both: elsewhere, not closed, inside the text, both said', () => {
  const b = body('entry_second_outcome_v1')
  for (const w of ['SECOND_SECTION_ELSEWHERE', 'SECOND_SECTION_NOT_CLOSED', 'SECOND_SECTION_INSIDE_TEXT', 'SECOND_SECTION_SAYS_BOTH', 'SECOND_SECTION_REPEATED', 'SECOND_SECTION_NOT_READ']) expect(b).toContain(w)
  expect(body('entry_second_block_v1')).toContain("when s.behind > 1 then")
  expect(b).toMatch(/strpos\(v_loc ->> 'clause', E'\\n'\) = 0\s+and \(rtrim.*q\.no_ask.* or not exists \(select 1 from unnest\(q\.asks\)/)
})

test('the proofs, the writer and the comparison ask the same question', () => {
  for (const f of ['admit_now_entry_clause_proofs_v1(uuid[])', 'course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', 'admit_now_entry_replace_v1(uuid[],text,boolean,uuid[])']) expect(sql).toContain(`'security.${f}'`)
  expect(sql.match(/security\.entry_second_outcome_v1\((r\.pid|c\.provider_id|v_provider)/g)?.length).toBe(3)
  expect(sql).toMatch(/length\(replace\(d, r\.a, ''\)\)\) \/ length\(r\.a\) <> 1 then raise exception/)
})

test('the second rows go in with the text or nothing does, and no person is asked for the text alone', () => {
  const b = body('course_entry_second_write_v1')
  for (const w of ["raise exception 'aentry:SECOND_ROW_NOT_WRITTEN", "raise exception 'aentry:SECOND_ROW_WITHOUT_TEXT'", "'contract', 's2333'", 'insert into pipeline.admin_control_events']) expect(b).toContain(w)
  expect(sql).toContain("return jsonb_build_object('ok', false, 'held', 'SECOND_SECTION_' || v_l4_why)")
  expect(sql.indexOf('v_second := security.course_entry_second_write_v1(')).toBeLessThan(sql.indexOf("v_pub := security.gdam_publish_v1(array[c.id], 'courses', 'entry');$b$"))
})

test('both feeds are read back for the second rows, and nothing is dropped, scheduled or open to callers', () => {
  expect(sql).toContain("not security.entry_second_in_feed_v1(c.id, v2->'item'->'entry') then v_c2 := 'mismatch'")
  expect(sql).toContain("not security.entry_second_in_feed_v1(c.id, v3->'item'->'entry') then v_c3 := 'mismatch'")
  expect(code).not.toMatch(/\b(drop|truncate|delete from|create temp|cron\.schedule)\b/i)
  expect(sql).toMatch(/entry_second_in_feed_v1\(uuid, jsonb\) from public, anon, authenticated/)
})
