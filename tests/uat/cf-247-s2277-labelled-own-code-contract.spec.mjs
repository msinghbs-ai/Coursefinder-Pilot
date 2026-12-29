// Guards: CF-247 s2277 Identity-LabelledOwnCode (COORD-S1 releases 448 §3, 450 §3, 451 §3): the register code a page labels as its own decides which course the page is, both ways; codes
// of related courses no longer hold it, and a matching name never proves a course against another label. No rule, no label or an older read: as before. Invented pages only.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { build } from 'esbuild'
import { cluster } from '../fixtures/untether-acceptance/pg.mjs'

const OPS = 'cloudflare/reader-burst/container/ops', M = fs.readFileSync(`tests/fixtures/migration-parts/reader_build_20261230/${fs.readdirSync('tests/fixtures/migration-parts/reader_build_20261230').find((x) => x.endsWith('_cf247_s2277_labelled_own_code.sql'))}`, 'utf8')
const RULE = ['Own number: [A-Z]{2}-[0-9]{3}\\s+Register code: ([0-9A-Z]{4})\\M']
let R, pg
test.beforeAll(async () => {
  const t = fs.mkdtempSync(path.join(os.tmpdir(), 's2277-'))
  for (const f of ['op-own-code-label.ts', 'op-pg-regex.ts']) fs.copyFileSync(`${OPS}/${f}`, path.join(t, f))
  fs.copyFileSync('supabase/functions/coverage-sweep/d74-proof.ts', path.join(t, 'd74-proof.ts'))
  for (const f of ['ondemand.ts', 'page-text.ts', 'page-meta.ts']) fs.copyFileSync(`supabase/functions/coverage-sweep/${f}`, path.join(t, f))
  await build({ entryPoints: [path.join(t, 'op-own-code-label.ts')], bundle: true, format: 'esm', platform: 'neutral', outfile: path.join(t, 'o.mjs') })
  R = (await import(path.join(t, 'o.mjs'))).ownCodeLabels
})
test.afterAll(() => pg?.stop())

test('the reading: only the labelled code, whole and at its place; related codes are not listed; no rule gives no answer', () => {
  const text = 'Course One\nOwn number: AB-100\nRegister code: A111\nRelated\nCourse Two Register code: B222'
  const a = R(text, RULE)
  expect(a.codes.map((c) => c.code)).toEqual(['A111'])
  expect(text.slice(a.codes[0].start, a.codes[0].end)).toBe(a.codes[0].quote)
  expect(a.rule).toEqual(RULE)
  expect(R(text, [])).toBeNull()
  expect(R(text, null)).toBeNull()
  expect(R('Nothing here', RULE).codes).toEqual([])
  expect(R('Own number: AB-100 Register code: A111. Own number: AB-100 Register code: A111. Own number: AB-101 Register code: C333', RULE).codes.map((c) => c.code)).toEqual(['A111', 'C333'])
})

test('the reading refuses by name: a cut code, a pattern without exactly one group, a pattern that does not translate; case is kept', () => {
  expect(R('Label: A1112', ['Label: ([A-Z][0-9]{3})'])).toMatchObject({ problem: 'CODE_CUT', codes: [] })
  expect(R('Label: A111', ['Label: [A-Z][0-9]{3}'])).toMatchObject({ problem: 'RULE_NEEDS_ONE_GROUP' })
  expect(R('Label: A111', ['(Label): ([A-Z][0-9]{3})'])).toMatchObject({ problem: 'RULE_NEEDS_ONE_GROUP' })
  expect(R('Label: A111', ['Label: ([[:bogus:]]+)'])).toMatchObject({ problem: 'RULE_NOT_TRANSLATED' })
  expect(R('Label: contact', ['Label: ([0-9A-Z]{7})']).codes).toEqual([])
})

test('the route and the gateway carry the rule only where a university has one; a PDF copy is read as before', () => {
  const sv = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8'), gw = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
  expect(sv).toContain('const own = prepared && !isPdf ? ownCodeLabels(prepared.text, j.own_code_labels) : null')
  expect(sv).toContain('...(own ? { own_label: own } : {})')
  expect(gw).toContain('m.settings?.own_code_labels?.[it.provider_id] ? { own_code_labels: m.settings.own_code_labels[it.provider_id] } : {}')
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toContain('COPY cloudflare/reader-burst/container/ops/op-own-code-label.ts ./reader/')
})

test('the migration edits the two live functions in place, writes no value, and the identity answers both ways', () => {
  test.setTimeout(90000)
  expect(M).toMatch(/^-- Replaces: security\.course_identity_outcome_v2/m)
  expect(M).toMatch(/^-- Retires: nothing$/m)
  expect(M.replace(/^--.*$/gm, '')).not.toMatch(/\b(drop|delete|truncate)\b|https?:|reader_rule_set_v1|cricos|nzqa/i)
  pg = cluster()
  const live = (n) => fs.readFileSync(`tests/fixtures/s2277/${n}.live.sql`, 'utf8'), u = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`
  pg.sql(fs.readFileSync('tests/fixtures/s2277/stand-ins.sql', 'utf8') + 'set check_function_bodies = off;\n' + live('course_identity_outcome_v2') + live('svc_ondemand_submit_v1'))
  const rule = JSON.stringify(RULE).replace(/'/g, "''"), uni = u(1)
  pg.sql(`insert into ref.countries values('${u(9)}','ZZ'); insert into ref.registration_schemes values('zreg','course_registration','active','ZZ'); insert into catalogue.providers values('${uni}','${u(9)}');
    insert into catalogue.courses values('${u(11)}','${uni}','active','Course One'),('${u(12)}','${uni}','active','Course Two'),('${u(13)}','${uni}','closed','Course Three');
    insert into catalogue.course_registrations values('${u(11)}','zreg','active','A111'),('${u(12)}','zreg','active','B222'),('${u(13)}','zreg','active','C333');`)
  // each page: the codes today's reading lists, the title, and the labelled answer (null: read before the rule)
  const lab = (codes, r = RULE) => ({ rule: r, codes: codes.map((code) => ({ code })) })
  const pages = {
    'related codes beside its own': [['A111', 'B222'], 'Course One', lab(['A111'])],
    'own code only under the label': [[], 'Another wording', lab(['A111'])],
    'name matches, label says another course': [[], 'Course One', lab(['B222'])],
    'name matches, label is no active course': [[], 'Course One', lab(['X999'])],
    'name matches, label is a closed course': [[], 'Course One', lab(['C333'])],
    'two labels': [['A111'], 'Course One', lab(['A111', 'B222'])],
    'no label printed': [['A111'], 'Course One', lab([])],
    'read before the rule': [['A111', 'B222'], 'Course One', null],
    'name matches, label not read yet': [[], 'Course One', null],
    'own code printed, label not read yet': [['A111'], 'Course One', null],
    'only a related code listed, label not read yet': [['B222'], 'Course One', null],
    'only a related code listed, label names the own one': [['B222'], 'Course One', lab(['A111'])],
    'only a related code listed, label is no active course': [['B222'], 'Course One', lab(['X999'])],
    'own code printed, no label printed': [['A111'], 'Another wording', lab([])],
    'name matches, no label printed': [[], 'Course One', lab([])],
    'read with an older rule': [['A111', 'B222'], 'Course One', lab(['A111'], ['other (x)'])],
    'the rule was not read': [['A111'], 'Course One', { rule: RULE, codes: [], problem: 'CODE_CUT' }] }
  const names = Object.keys(pages)
  pg.sql(names.map((n, i) => { const [codes, title, own] = pages[n], e = u(100 + i), j = (o) => `'${JSON.stringify(o).replace(/'/g, "''")}'::jsonb`
    return `insert into pipeline.evidence_artifacts values('${e}','h${i}','${uni}','{}','https://uni.invalid/${i}','x');
      insert into pipeline.reader_job_items values('${e}','fields_v1','r',true),('${e}','page_text_v1','r',true);
      insert into pipeline.reader_job_results(evidence_id,route,status,evidence_sha256,reader_version,output) values('${e}','fields_v1','ok','h${i}','r',${j({ zreg_codes: codes, ...(own ? { own_label: own } : {}) })}),('${e}','page_text_v1','ok','h${i}','r',${j({ title, text: title })});` }).join('\n'))
  const all = () => Object.fromEntries(names.map((n, i) => [n, pg.sql(`select outcome || ' ' || coalesce(right(course_id::text, 2), reason) from security.course_identity_outcome_v2('${uni}','${u(100 + i)}')`)]))
  const today = all()
  pg.sql(`begin;\n${M}\ncommit;`)
  expect(all()).toEqual(today)  // the key without a value changes nothing
  expect(today['related codes beside its own']).toBe('hold contradiction_other_active_code')
  expect(today['name matches, label says another course']).toBe('matched 11')
  expect(today['name matches, label not read yet']).toBe('matched 11')
  expect(today['only a related code listed, label not read yet']).toBe('matched 12')  // the fault: a related course's code alone proves that course today
  pg.sql(`insert into pipeline.reader_rules values('all','own_code_labels','${rule}')`)
  expect(all()).toEqual({
    'related codes beside its own': 'matched 11', 'own code only under the label': 'matched 11', 'name matches, label says another course': 'matched 12',
    'name matches, label is no active course': 'hold contradiction_code_not_active_here', 'name matches, label is a closed course': 'hold contradiction_code_not_active_here',
    'two labels': 'hold contradiction_other_active_code', 'no label printed': today['no label printed'], 'read before the rule': 'hold own_code_label_unread',
    'name matches, label not read yet': 'hold own_code_label_unread', 'own code printed, label not read yet': 'hold own_code_label_unread',
    'only a related code listed, label not read yet': 'hold own_code_label_unread', 'only a related code listed, label names the own one': 'matched 11',
    'only a related code listed, label is no active course': 'hold contradiction_code_not_active_here', 'own code printed, no label printed': 'matched 11', 'name matches, no label printed': 'matched 11',
    'read with an older rule': 'hold own_code_label_unread', 'the rule was not read': 'hold own_code_label_not_read' })
})
