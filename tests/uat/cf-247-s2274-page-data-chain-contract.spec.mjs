// Guards: CF-247 s2274 (COORD-S1 releases 444 §1, 445 §1 and 447 §1): the whole chain on a scratch database: the container's own reading of the page's code and of the data answer,
// the source found for each course, the submit, the proofs and the writer of s2269. Only the tables around it are stand-ins. Invented pages and answers only.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { cluster } from '../fixtures/untether-acceptance/pg.mjs'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const PARTS = 'tests/fixtures/migration-parts/reader_build_20261230', file = (n) => { const d = fs.readdirSync(PARTS).some((x) => x.endsWith(n)) ? PARTS : 'supabase/migrations'; return fs.readFileSync(`${d}/${fs.readdirSync(d).find((x) => x.endsWith(n))}`, 'utf8') }
const base = file('_cf247_s2269_entry_country_rows.sql'), sql = file('_cf247_s2274_entry_page_data_rows.sql')
const parts = base.slice(base.indexOf('create or replace function security.entry_country_rows_rule_v1'), base.indexOf('-- the new key\'s format in the rule check')) + base.slice(base.indexOf('do $lists$'), base.indexOf('do $post$'))
const uid = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`, q = (s) => `'${String(s).replace(/'/g, "''")}'`, uni = uid(1), courses = 'array(select id from catalogue.courses order by id)'
const RULE = ['data=json_rows', 'code=Own code: ([A-Z]{2}-[0-9]{3})\\s+Register code: ([0-9A-Z]{2})', 'address=/answers/[0-9]+/{code}$']
const pair = (own, reg) => `Page\nOwn code: ${own}\nRegister code: ${reg}\nRelated: other`
const PAGES = [['one', 'C0', pair('AB-100', 'C0')], ['wrong page', 'C1', pair('AB-100', 'C0')], ['two codes', 'C2', `${pair('AB-102', 'C2')}\n${pair('AB-103', 'C2')}`], ['no code', 'C3', 'Page'], ['not stored', 'C4', pair('AB-104', 'C4')], ['two addresses', 'C5', pair('AB-105', 'C5')],
  ['unread answer', 'C6', pair('AB-106', 'C6')]]
let pg
test.afterAll(() => pg?.stop())

test('one course, one code, one stored answer: its rows are written under the course and cite the answer; every other case is held by name', async () => {
  test.setTimeout(90000)
  const O = await loadOps(), C = O.countryRows
  pg = cluster()
  const run = (s) => pg.sql(s).split('\n').pop()
  pg.sql(fs.readFileSync('tests/fixtures/s2269/stand-ins.sql', 'utf8') + 'set check_function_bodies = off;\n' + ['reader_rule_check_v1', 'entry_matrix_review_apply_v1', 'aer_partial_admit_v1', 'aer_matrix_machine_exclusions_v1'].map((n) => fs.readFileSync(`tests/fixtures/s2269/${n}.live.sql`, 'utf8')).join('\n') + parts + fs.readFileSync('tests/fixtures/s2269/stand-ins-s2274.sql', 'utf8') + 'begin;' + sql + 'commit;')
  const evidence = (id, url, h, minutes = 0) => `insert into pipeline.evidence_artifacts(id,entity_id,source_url,content_hash,captured_at) values('${id}','${uni}','https://uni.invalid${url}','${h}',now() + interval '${minutes} min');`
  pg.sql(`insert into pipeline.reader_rules values(${q(uni)},${q(JSON.stringify(RULE))}); insert into catalogue.providers(id) values('${uni}'); insert into pipeline.aer_table_mappings(provider_id,url_like,version,mapping) values('${uni}','https://uni.invalid/answers/%',3,'{"shape":"json_rows"}');`
    + PAGES.map(([n, code, t], i) => { const c = uid(10 + i), e = uid(100 + i), h = String(i).repeat(64); return `insert into catalogue.courses(id,provider_id,course_code,canonical_title,stable_key) values('${c}','${uni}','${code}',${q(n)},'k${i}');
      insert into pipeline.coverage_course_pages(course_id,evidence_id,provider_id) values('${c}','${e}','${uni}'); ${evidence(e, `/p/${i}`, h)}
      insert into pipeline.reader_job_results(evidence_id,route,output,evidence_sha256) values('${e}','page_text_v1',jsonb_build_object('text',${q(t)}),'${h}'),('${e}','fields_v1','{"international_view":true}','${h}');` }).join('\n')
    + evidence(uid(200), '/answers/1/AB-100', 'a'.repeat(64)) + evidence(uid(201), '/answers/1/AB-100', 'b'.repeat(64), 5) + evidence(uid(202), '/answers/1/AB-1000', 'c'.repeat(64)) + evidence(uid(203), '/answers/5/AB-105', 'd'.repeat(64)) + evidence(uid(204), '/answers/6/AB-105', 'e'.repeat(64))
    + evidence(uid(205), '/answers/7/AB-106', '9'.repeat(64)))
  const held = () => JSON.parse(run(`select jsonb_object_agg(t, r) from (select k.canonical_title t, jsonb_agg(z.reason order by z.country_code, z.reason) r from security.admit_now_country_rows_proofs_v1(${courses}) z join catalogue.courses k on k.id=z.course_id group by 1) y`))
  const asked = JSON.parse(run(`select jsonb_agg(to_jsonb(x) order by x.intake_id) from security.untether_op_cases_v1('course_country_rows','${uni}') x`))
  expect(asked).toHaveLength(PAGES.length)
  const store = (a) => { const x = C.answer({ evidence: { content_type: 'text/plain' }, rules: { keys: a.keys }, input: a.input }, new TextEncoder().encode(a.printed)); expect(x.ok).toBe(true)
    pg.sql(`insert into pipeline.untether_op_answers values('course_country_rows','${a.ref.copy}','${a.ref.registration}','${a.ref.rules}','b1','${a.evidence_id}',${q(JSON.stringify(x))})`) }
  asked.slice(0, -1).forEach(store)
  expect(held()).toMatchObject({ one: ['PAGE_DATA_NOT_READ'], 'unread answer': ['NO_SIGNED_READING'] })  // the page prints its register code beside its own code: it says itself whose the code is
  store(asked.at(-1))
  const want = { one: ['PAGE_DATA_NOT_READ'], 'wrong page': ['OWN_CODE_OF_ANOTHER_COURSE'], 'two codes': ['OWN_CODE_AMBIGUOUS'], 'no code': ['OWN_CODE_NOT_PRINTED'], 'not stored': ['PAGE_DATA_NOT_STORED'], 'two addresses': ['DATA_ADDRESS_AMBIGUOUS'], 'unread answer': ['PAGE_DATA_NOT_READ'] }
  expect(held()).toEqual(want)
  const submit = () => JSON.parse(run(`select security.entry_page_data_submit_v1(${courses},'chain spec proof','spec')`))
  expect(submit()).toMatchObject({ items: 2, held: { OWN_CODE_OF_ANOTHER_COURSE: 1, OWN_CODE_AMBIGUOUS: 1, OWN_CODE_NOT_PRINTED: 1, PAGE_DATA_NOT_STORED: 1, DATA_ADDRESS_AMBIGUOUS: 1 } })
  const sent = JSON.parse(run('select body from pipeline.sent'))
  expect(sent.evidence_ids).toEqual([uid(201), uid(205)])  // the newest copy of the one address; stored copies only
  expect(Object.keys(sent.settings.mappings_by_evidence)).toEqual([uid(201), uid(205)])
  // the data answer as the container's JSON reader reads it, where that reader is in the tree (s2272); its row shape otherwise
  let rows = [{ country_code: 'AA', qualification_name: 'Award One', grade_scale: 'percentage', min_grade: '62%', min_value: 62, quote: 'Aland | Award One | 62%', conditions: { reader: 'json-rows-v1', note: 'best four', line: 'the whole line', own_column: { column: '1', stated: 2 } } }]
  if (O.jsonRows) {
    const mapping = { shape: 'json_rows', study_level: 'Bachelor', records: { fields: ['list=', 'country=land', 'qualification=name', 'mark=need', 'note=how'], marks: ['percentage=([0-9.]+)%'] } }
    const a = await O.jsonRows.answer(mapping.records, new TextEncoder().encode('[{"land":"Aland","name":"Award One","need":"62%","how":"best four"}]'), 1 << 20)
    rows = O.jsonRows.entryAnswer(a.result.rows, mapping, [{ a2: 'AA', a3: 'AAA', name: 'Aland' }]).answer.rows
  }
  Object.assign(rows[0].conditions, { line: 'the whole line', own_column: { column: '1', stated: 2 } })
  const reading = (version) => `insert into pipeline.reader_job_results(evidence_id,route,output,evidence_sha256,reader_version) values('${uid(201)}','entry_tables_v1',${q(JSON.stringify({ ok: true, proven: true, reader: 'json-rows-v1', result: { rows, mapping_version: `${uni}:v3` } }))},'${'b'.repeat(64)}','${version}')`
  pg.sql(reading('entry-tables-v1@x#b0#y'))
  expect(held()).toEqual(want)  // a reading of another reader build does not count
  pg.sql(reading('entry-tables-v1@x#b1#y'))
  expect(held()).toEqual({ ...want, one: ['ROW_VERIFIED'] })
  expect(JSON.parse(run(`select security.admit_now_country_rows_v1(${courses},'chain spec proof',false)`))).toMatchObject({ admitted: 1, feeds: { website: { showing: 1 }, zoho: { showing: 1 } } })
  expect(JSON.parse(run('select jsonb_agg(to_jsonb(m)) from catalogue.provider_entry_matrix m'))).toMatchObject([{ course_id: uid(10), min_grade: '62%', evidence_id: uid(201), source_url: 'https://uni.invalid/answers/1/AB-100', content_hash: 'b'.repeat(64),
    conditions: { reader: 'entry_tables_v1', note: 'best four', line: 'the whole line', own_column: { column: '1', stated: 2 }, course_page: uid(100), own_code: 'AB-100', register_code_beside: 'C0' } }])
  expect(submit()).toMatchObject({ items: 1, held: { ALREADY_READ: 1 } })
  // a newer mapping makes the old reading count for nothing
  pg.sql(`insert into pipeline.aer_table_mappings(provider_id,url_like,version,mapping) values('${uni}','https://uni.invalid/answers/%',4,'{"shape":"json_rows"}')`)
  expect(held()).toMatchObject({ one: ['PAGE_DATA_NOT_READ'] })
  // a rule that names only the page's own code: every active course must have been assessed before a code is said to be one course's, also one with no bound page
  pg.sql(`update pipeline.reader_rules set v=${q(JSON.stringify(['data=json_rows', 'code=Own code: ([A-Z]{2}-[0-9]{3})', RULE[2]]))}; insert into catalogue.courses(id,provider_id,course_code,canonical_title,stable_key) values('${uid(30)}','${uni}','C30','no page','k30')`)
  JSON.parse(run(`select jsonb_agg(to_jsonb(x)) from security.untether_op_cases_v1('course_country_rows','${uni}') x`)).forEach(store)
  expect(held()).toMatchObject({ one: ['OWN_CODES_NOT_ALL_READ'], 'unread answer': ['OWN_CODES_NOT_ALL_READ'], 'no page': ['NO_BOUND_PAGE'] })
  pg.sql(`update catalogue.courses set lifecycle_status='closed' where id='${uid(30)}'`)
  expect(held()).toMatchObject({ one: ['OWN_CODE_ON_TWO_COURSES'], 'wrong page': ['OWN_CODE_ON_TWO_COURSES'], 'no code': ['OWN_CODE_NOT_PRINTED'], 'unread answer': ['PAGE_DATA_NOT_READ'] })
})
