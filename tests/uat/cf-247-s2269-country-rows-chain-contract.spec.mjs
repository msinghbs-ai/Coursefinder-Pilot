// Guards: CF-247 s2269 (COORD-S1 release 447 §1): the whole chain on a scratch database: the question the migration asks, the container operation's own answer, the proofs, the writer, both
// feeds read back, the second run and the reverse. Only the tables around it are stand-ins (tests/fixtures/s2269/stand-ins.sql). Invented pages only.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { cluster } from '../fixtures/untether-acceptance/pg.mjs'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const PARTS = 'tests/fixtures/migration-parts/reader_build_20261230', file = (n) => { const d = fs.readdirSync(PARTS).some((x) => x.endsWith(n)) ? PARTS : 'supabase/migrations'; return fs.readFileSync(`${d}/${fs.readdirSync(d).find((x) => x.endsWith(n))}`, 'utf8') }
const sql = file('_cf247_s2269_entry_country_rows.sql')
const parts = sql.slice(sql.indexOf('create or replace function security.entry_country_rows_rule_v1'), sql.indexOf('-- the new key\'s format in the rule check')) + sql.slice(sql.indexOf('do $lists$'), sql.indexOf('do $post$'))
const uid = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`, q = (s) => `'${String(s).replace(/'/g, "''")}'`, uni = uid(1), courses = 'array(select id from catalogue.courses order by id)'
const RULE = ['row:AA|percentage|below|Award One=Award One', 'row:BB|gpa|beside|Award Two=Award Two with GPA ([0-9.]+)', 'year=For ([0-9]{4}) entry']
const PAGES = [['one', '\u{1F393} For 2027 entry\nAward One\n60%\nAward Two with GPA 2.8 and English at 60'], ['two marks', 'For 2027 entry\nAward One\n60%\nAward One\n65%\nAward Two with GPA 2.8'], ['old year', 'For 2026 entry\nAward One\n60%'],
  ['sibling', 'For 2027 entry\nAward One\n60%'], ['locked', 'For 2027 entry\nAward One\n60%'], ['unread', 'For 2027 entry\nAward One\n60%'], ['forged', 'For 2027 entry\nAward One\n60%'], ['stale', 'For 2027 entry\nAward One\n60%']]
let pg
test.afterAll(() => pg?.stop())

test('question, signed answer, proofs, write, both feeds, second run, reverse; every bad case is held by name', async () => {
  test.setTimeout(90000)
  const C = (await loadOps()).countryRows
  pg = cluster()
  const run = (s) => pg.sql(s).split('\n').pop()
  pg.sql(fs.readFileSync('tests/fixtures/s2269/stand-ins.sql', 'utf8') + 'set check_function_bodies = off;\n' + ['reader_rule_check_v1', 'entry_matrix_review_apply_v1', 'aer_partial_admit_v1', 'aer_matrix_machine_exclusions_v1'].map((n) => fs.readFileSync(`tests/fixtures/s2269/${n}.live.sql`, 'utf8')).join('\n') + parts)
  expect(run("select md5(prosrc) from pg_proc where proname = 'reader_rule_check_v1'")).toBe('7d61bfbb26c2102dfa62b46a02d79d74')  // the live rule check with one branch added, nothing else
  // the older route: the live functions with one place each, so that one route writes a course's rows for a country
  for (const [n, m] of [['entry_matrix_review_apply_v1', 'a7ae6d9f707a7ab5371886e43002b046'], ['aer_partial_admit_v1', 'fc07ec28113c162d8dd49f67b1d59ef5'], ['aer_matrix_machine_exclusions_v1', 'ed77af51703ab8877fc101c8d626192e']]) expect(run(`select md5(prosrc) from pg_proc where proname = '${n}'`), n).toBe(m)
  pg.sql(`insert into pipeline.reader_rules values(${q(uni)},${q(JSON.stringify(RULE))}); insert into pipeline.manual_locks values('course',${q(uid(14))},'entry_matrix');` + PAGES.map(([n, t], i) => {
    const c = uid(10 + i), e = uid(100 + i), h = String(i).repeat(64)
    return `insert into catalogue.courses(id,provider_id,course_code,canonical_title,stable_key) values('${c}','${uni}','C${i}',${q(n)},'k${i}'); insert into pipeline.coverage_course_pages(course_id,evidence_id,provider_id) values('${c}','${e}','${uni}');
      insert into pipeline.evidence_artifacts(id,entity_id,source_url,content_hash) values('${e}','${uni}','https://uni.invalid/${i}','${h}');
      insert into pipeline.reader_job_results(evidence_id,route,output,evidence_sha256) values('${e}','page_text_v1',jsonb_build_object('text',${q(t)}),'${n === 'stale' ? 'f'.repeat(64) : h}'),('${e}','fields_v1','{"international_view":true}','${h}');` }).join('\n'))
  const asked = JSON.parse(run(`select jsonb_agg(to_jsonb(x)) from security.untether_op_cases_v1('course_country_rows','${uni}') x`))
  expect(asked).toHaveLength(7)  // the stale copy has no text of its own bytes to ask about
  for (const a of asked) {
    const name = PAGES[Number(a.intake_id.slice(-2)) - 10][0]
    if (name === 'unread') continue
    const x = C.answer({ evidence: { content_type: 'text/plain' }, rules: { keys: a.keys }, input: a.input }, new TextEncoder().encode(a.printed))
    expect(x).toMatchObject({ ok: true, unbacked_values: [] })
    if (name === 'forged') x.spans[0].start++
    pg.sql(`insert into pipeline.untether_op_answers values('course_country_rows','${a.ref.copy}','${a.ref.registration}','${a.ref.rules}','b1','${a.evidence_id}',${q(JSON.stringify(x))})`)
  }
  const reasons = JSON.parse(run(`select jsonb_object_agg(t, r) from (select k.canonical_title t, jsonb_agg(z.reason order by z.country_code) r from security.admit_now_country_rows_proofs_v1(${courses}) z join catalogue.courses k on k.id=z.course_id group by 1) y`))
  expect(reasons).toEqual({ one: ['ROW_VERIFIED', 'ROW_VERIFIED'], 'two marks': ['TWO_MARKS_FOR_ONE_LABEL', 'ROW_VERIFIED'], 'old year': ['YEAR_NOT_CURRENT'], sibling: ['IDENTITY_NOT_THIS_COURSE'], locked: ['MANUAL_LOCK'], unread: ['NO_SIGNED_READING'],
    forged: ['SIGNED_READING_NOT_ON_COPY'], stale: ['PAGE_TEXT_NOT_READ'] })
  const call = (list, go) => JSON.parse(run(`select security.admit_now_country_rows_v1(${list},'chain spec proof',${!go})`)), rows = () => Number(run('select count(*) from catalogue.provider_entry_matrix'))
  expect(call(courses, false).admitted).toBe(0)
  expect(rows()).toBe(0)
  const w = call(courses, true)
  expect(w).toMatchObject({ admitted: 3, feeds: { website: { showing: 3 }, zoho: { showing: 3 } } })
  expect(rows()).toBe(3)
  const kept = JSON.parse(run(`select to_jsonb(m) from catalogue.provider_entry_matrix m where course_id='${uid(10)}' and country_code='BB'`))
  expect(kept).toMatchObject({ min_grade: '2.8', min_value: 2.8, grade_scale: 'gpa', quote: 'Award Two with GPA 2.8', conditions: { line: 'Award Two with GPA 2.8 and English at 60', reader: 'course_country_rows' }, provenance: { signed_reading: { operation: 'course_country_rows', reader_build: 'b1' } } })
  expect(call(courses, true)).toMatchObject({ admitted: 0, counts: { ALREADY: 3 } })
  pg.sql("update catalogue.provider_entry_matrix set status='inactive', withdrawal_reason='x' where country_code='AA'")
  expect(call(`array['${uid(10)}'::uuid]`, true).counts).toEqual({ ALREADY: 1, WITHDRAWN_BEFORE: 1 })
  // withdrawn from an earlier capture: the same mark is not brought back by the newer copy; another mark for it is a new statement of the page
  pg.sql(`update catalogue.provider_entry_matrix set evidence_id='${uid(999)}' where country_code='AA'`)
  expect(call(`array['${uid(10)}'::uuid]`, true).counts).toEqual({ ALREADY: 1, WITHDRAWN_BEFORE: 1 })
  pg.sql("update catalogue.provider_entry_matrix set min_value=61, min_grade='61%' where country_code='AA'")
  expect(call(`array['${uid(10)}'::uuid]`, false).counts).toEqual({ ALREADY: 1, ROW_VERIFIED: 1 })
  // a feed that prints another mark for the same qualification stops the call, and nothing is kept
  pg.sql(`delete from catalogue.provider_entry_matrix; create or replace function public.zoho_v3_course(k text, cc text) returns jsonb language sql stable as 'select ''{"rows":[{"qualification":"Award One","min_grade":"61%","scale":"percentage"}]}''::jsonb'`)
  const undone = (w, why) => { expect(w).toMatchObject({ admitted: 0, courses: 0, feeds: {}, counts: { FEED_DOES_NOT_SHOW: 2 } }); expect(w.rows).toHaveLength(1); expect(w.rows[0].detail).toMatch(why); expect(Number(run("select count(*) from pipeline.admin_control_events where action='course_country_row_insert'"))).toBe(events) }
  const events = Number(run("select count(*) from pipeline.admin_control_events where action='course_country_row_insert'"))
  undone(call(`array['${uid(10)}'::uuid]`, true), /CONSUMER_MISMATCH: the zoho feed .*\(other\)/)
  expect(rows()).toBe(0)
  // a feed that answers before the write and then gives nothing, an error, or fails, stops the call too: no written row is ever counted without both feeds showing it
  const feed = (body) => pg.sql(`create or replace function public.zoho_v3_course(k text, cc text) returns jsonb language plpgsql stable as $f$ begin ${body} end $f$`), written = 'exists (select 1 from catalogue.provider_entry_matrix)'
  for (const bad of ['return null;', `return '{"error":"x"}';`, "raise exception 'down';"]) {
    feed(`if ${written} then ${bad} end if; return '{}';`)
    undone(call(`array['${uid(10)}'::uuid]`, true), /CONSUMER_MISMATCH: the zoho feed .*\(no_answer\)/)
    expect(rows()).toBe(0)
    // a course a feed does not carry is held before anything is written
    feed(bad)
    expect(call(`array['${uid(10)}'::uuid]`, true), bad).toMatchObject({ admitted: 0, counts: { NOT_IN_BOTH_FEEDS: 2 } })
    expect(rows()).toBe(0)
  }
  // two courses in one call, one with a feed that fails after the write: the healthy one is kept with its receipts, the other leaves nothing
  for (const bad of ['return null;', "raise exception 'down';", `return '{"rows":[]}';`]) {
    feed(`if k = 'k0' and exists (select 1 from catalogue.provider_entry_matrix where course_id='${uid(10)}') then ${bad} end if; return public.website_v3_course(k, cc);`)
    const both = call(`array['${uid(10)}','${uid(11)}']::uuid[]`, true)
    expect(both, bad).toMatchObject({ admitted: 1, courses: 1, counts: { ADMITTED: 1, FEED_DOES_NOT_SHOW: 2, TWO_MARKS_FOR_ONE_LABEL: 1 }, feeds: { website: { showing: 1 }, zoho: { showing: 1 } } })
    expect(both.rows.map((r) => [r.course_id, r.outcome])).toEqual([[uid(10), 'FEED_DOES_NOT_SHOW'], [uid(11), 'TWO_MARKS_FOR_ONE_LABEL'], [uid(11), 'ADMITTED']])
    expect(run('select string_agg(distinct course_id::text, \',\') from catalogue.provider_entry_matrix')).toBe(uid(11))
    expect(Number(run("select count(*) from pipeline.admin_control_events where action='course_country_row_insert'")) - events).toBeGreaterThan(0)
    pg.sql(`delete from catalogue.provider_entry_matrix`)
  }
  pg.sql(`update pipeline.reader_rules set v='["row:AA|percentage|below|Award One=Award One"]'`)
  expect(call(`array['${uid(10)}'::uuid]`, false).counts).toEqual({ NO_SIGNED_READING: 1 })
})
