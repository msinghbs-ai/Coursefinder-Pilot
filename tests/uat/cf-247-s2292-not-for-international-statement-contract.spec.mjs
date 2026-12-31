// Guards: CF-247 s2292 Outcome-NotForInternationalStatement (COORD-S1 releases 241 §5, 353 §2 (a), 468 §1): the university's own words that a course is not for international students, on a student visa or from a country, open one Layer 4 item per course; a person decides; no value is written or withdrawn; the words are configuration
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2292_not_for_international_statement.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2292_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const read = bodyOf('course_not_international_read_v1'), open = bodyOf('course_not_international_open_v1'), decide = bodyOf('layer4_course_not_international_inbox_decide_v1'), rules = bodyOf('course_not_international_rules_v1')
const t = fs.readFileSync('supabase/tests/s2292_not_for_international_statement.sql', 'utf8')

test('it writes only its own two tables, the event log and the registers: no value, link, page or status, no job, setting or consumer object', () => {
  const writes = [...new Set([...code.matchAll(/\b(?:insert\s+into|update|delete\s+from)\s+((?:pipeline|catalogue|ref|search|api|private)\.\w+)/gi)].map((m) => m[1]))].sort()
  expect(writes).toEqual(['pipeline.admin_control_events', 'pipeline.component_register', 'pipeline.course_not_international_items', 'pipeline.course_not_international_statements', 'pipeline.layer4_inbox_kind_hooks', 'pipeline.reader_rule_keys'])
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)|\bapi\.|website_v|zoho_v/i)
})

test('the words are configuration: one generic key, never set here; a wrong entry stops the whole reading', () => {
  expect(code).toMatch(/insert into pipeline\.reader_rule_keys[\s\S]*'not_international_statements'/)
  expect(code).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set_v1/)
  expect(rules).toContain("security.reader_rule_v1(p_provider, 'all', 'not_international_statements'")
  for (const f of ['no words after the scope', 'the scope is not known', 'a study level code is not known', 'not a regular expression']) expect(rules).toContain(f)
  expect(read.indexOf("'rule_invalid'")).toBeLessThan(read.indexOf('course_rank_copies_v1'))
  expect(code).not.toMatch(/https?:\/\/[a-z]|\b\d{6}[A-Z]\b|\bdomestic students only\b/i)
})

test('it reads signed text and signed rows only: the course\'s own copies and the registered entry documents, on the same bytes', () => {
  expect(read).toContain('security.course_rank_copies_v1(p_provider_id, co.id, null)')
  expect(read).toContain("r.route = 'entry_tables_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash")
  expect(read).toContain('i.result_reader_version = r.reader_version and i.fenced')
  for (const w of ['LINK_NOT_OWN_HOST', 'DOMESTIC_VIEW_SELECTED', 'ADDRESS_OF_ANOTHER_YEAR', 'IDENTITY_NOT_THIS_COURSE', 'COPY_NOT_OPEN', 'DOCUMENT_NOT_READ', 'DOCUMENT_READING_NOT_PROVEN']) expect(read).toContain(`'${w}'`)
})

test('the view flag is shown, never a condition; a country is exactly one row of ref.countries, any other is named', () => {
  const where = read.slice(read.indexOf('j as materialized'), read.indexOf('p as ('))
  expect(where).not.toContain('international_view')
  expect(read).toContain("'international_view', (select f.output->'international_view'")
  expect(read).toContain('from ref.countries n where')
  expect(read).toContain('coalesce(cardinality(m.ids), 0) <> 1')
  expect(read).toContain("w.v->'levels' ? upper(co.short_code)")
})

test('one item for a named course: COORD-S1 or the service role only; the same words never open it twice', () => {
  expect(open).toContain("coalesce(auth.role(), '') <> 'service_role'")
  expect(open).toContain('INVALID_INPUT: name the courses')
  for (const o of ['already open', 'already decided on the same words', 'left open: a copy or document is not read', 'closed: the words are no longer printed']) expect(open).toContain(`'${o}'`)
  expect(code).toMatch(/create unique index course_not_international_items_one_open [^;]*\(course_id\) where status = 'open'/)
  expect(code).toMatch(/create unique index course_not_international_items_one_accepted [^;]*\(course_id\) where status = 'accepted'/)
})

test('a person decides, rank 4 or above; the live values against the words are listed and stay', () => {
  expect(decide).toContain('auth.uid() is null or coalesce(security.current_role_rank(), 0) < 4')
  expect(decide).toContain('security.course_not_international_conflicts_v1(i.id)')
  expect(decide).not.toMatch(/catalogue\./)
  expect(code).toMatch(/revoke all on function[\s\S]*layer4_course_not_international_inbox_decide_v1\(text, text, text, text\) from public, anon, authenticated/)
})

test('the live test proves each part on the named cases and rolls back', () => {
  for (const k of ['(a)', '(b)', '(c)', '(d)', '(e)', '(f)', '(g)', "array['IN', 'NP']", 'bound_copy_silent', 'CF-DBTEST-PASSED s2292']) expect(t).toContain(k)
})
