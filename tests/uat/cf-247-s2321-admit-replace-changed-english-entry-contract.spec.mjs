// Guards: CF-247 s2321 Admit-ReplaceChangedEnglishAndEntry (UPDATE-CYCLE-V743.md section 5 piece 2): a changed English score or entry wording replaces the live one in one step with two receipts; the same value writes nothing; a failed new value leaves the old one live.
// Source contract on the migration (no database). The rolled-back database proofs are supabase/tests/s2321_admit_replace_changed_english.sql and s2321_admit_replace_changed_entry.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2321_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const english = bodyOf('admit_now_english_replace_v1'), entry = bodyOf('admit_now_entry_replace_v1'), back = bodyOf('admit_now_english_put_back_v1'), guard = bodyOf('admit_now_replace_guard_v1')
const tests = ['english', 'entry'].map((n) => fs.readFileSync(`supabase/tests/s2321_admit_replace_changed_${n}.sql`, 'utf8'))

test('exact replacements on the live definitions; nothing dropped, scheduled or set', () => {
  for (const m of ['f891a4d522ea86527691d4d7cb78d51d', 'a601485c860c27cdf6f83fa61740e4f8', '578b7d1d221e071a0c77ea5916d51785', '31aa6b8d5b0da5f724bbdb37f754084c', 'b2868cbf5dd530c49d2bd939a887495b', 'e3638d189e1f3670dfb27b7881a5cd46', '544a65e79b5150ea2a52fd0b93fa9ccb']) expect(sql).toContain(m)
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)/i)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect([...new Set([...code.matchAll(/\b(?:insert\s+into|update)\s+((?:pipeline|catalogue|ref|search|api|scholarship)\.\w+)/gi)].map((m) => m[1]))].sort()).toEqual(['catalogue.course_english_requirements', 'catalogue.course_entry_requirements', 'pipeline.admin_control_events', 'pipeline.component_register', 'pipeline.field_supersessions'])
})

test('both are a preview unless asked to write, and only the service role may call them', () => {
  expect(code.match(/p_preview boolean default true/g)).toHaveLength(2)
  for (const b of [english, entry, back]) expect(b).toContain("coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'")
  expect(code).toMatch(/revoke all on function [\s\S]*admit_now_english_put_back_v1\(bigint\[\], text, text\) from public, anon, authenticated/)
  for (const b of [english, entry]) expect(b.indexOf("p_preview then v_why := 'WOULD_REPLACE'")).toBeLessThan(b.indexOf('_row_withdraw_v1('))
})

test('the comparison uses the first-fill proofs as they are, and is always undone', () => {
  expect(english).toContain('security.admit_now_english_proofs_v1(array[v_course])'); expect(entry).toContain('security.admit_now_entry_clause_proofs_v1(array[v_course])')
  for (const b of [english, entry]) { expect(b.match(/raise exception 'arep:COMPARED'/g)).toHaveLength(1); expect(b).toContain("if v_msg <> 'arep:COMPARED' then raise; end if;") }
})

test('old out by the existing route, new in, one receipt each; anything that fails raises inside the course\'s own step', () => {
  expect(english).toContain('security.course_english_row_withdraw_v1('); expect(entry).toContain('security.course_entry_row_withdraw_v1('); expect(entry).toContain('security.admit_now_entry_clause_v1(array[v_course]')
  for (const b of [english, entry]) expect(b).toContain("raise exception 'arep:OLD_NOT_TAKEN_OUT")
  expect(english).toContain("raise exception 'arep:NOT_WRITTEN"); expect(english.match(/raise exception 'arep:CONSUMER_MISMATCH/g)).toHaveLength(2)
  expect(entry).toContain("is distinct from 'ADMITTED' then raise exception 'arep:%")
  expect(english).toContain("'old_out_receipt'"); expect(english).toContain('insert into pipeline.field_supersessions')
})

test('what is not replaced is held under its own name', () => {
  for (const w of ['SAME_COPY_READ_DIFFERENTLY', 'LIVE_FROM_ANOTHER_DOCUMENT', 'LIVE_FROM_NEWER_COPY', 'LIVE_WITHOUT_EVIDENCE']) expect(guard).toContain(w)
  for (const w of ['NOTHING_LIVE', 'MANUAL_LOCK', 'LIVE_ROW_HELD', 'OTHER_TESTS_NOT_PROVED', 'LIVE_SET_BY_A_PERSON', 'PUT_BACK_BEFORE', 'UNCHANGED']) expect(english).toContain(`'${w}'`)
  for (const w of ['NOTHING_LIVE', 'MANUAL_LOCK', 'LIVE_ROW_HELD', 'COUNTRY_ROWS_LIVE', 'STILL_PRINTED_OUTSIDE_CLAUSE', 'CLAUSE_WITHDRAWN_BEFORE', 'UNCHANGED']) expect(entry).toContain(`'${w}'`)
  expect(entry).toContain("(l.value->>'id')::uuid = any (coalesce(p_take_out, '{}'::uuid[]))")
})

test('a named course is read again although it has a live entry wording; the unnamed list is as it was', () => {
  expect(sql).toContain("c.id::text = any (string_to_array(coalesce(current_setting('cf.entry_named', true), ''), ','))")
  expect(sql).toContain("perform set_config('cf.entry_named', array_to_string(p_subjects, ','), true)")
  expect(entry.match(/svc_pilot_submit_nonce\(/g)).toHaveLength(1); expect(entry).toContain("'subjects', to_jsonb(g.ids)")
})

test('the old score goes back only while the row is as the replacement left it', () => {
  expect(back).toContain("(to_jsonb(q) - 'notes') is distinct from e.detail->'after' then v_why := 'ROW_CHANGED_SINCE'")
  expect(back).toContain("'corrects_event', v_id")
})

test('the database proofs cover the three lines of section 7 and roll back', () => {
  for (const t of tests) { expect(t).toContain('line 7'); expect(t).toContain('line 5'); expect(t).toContain('line 8'); expect(t).toMatch(/raise exception 'CF-DBTEST-PASSED s2321 (English|entry): /); expect(t).not.toMatch(/create\s+temp/i) }
})
