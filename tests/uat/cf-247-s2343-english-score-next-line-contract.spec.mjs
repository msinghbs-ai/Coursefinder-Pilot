// Guards: CF-247 s2343 English-ScoreOnNextLine (COORD-S1 release 582 section 7): the container answers the same invented blocks as the database, both blocks of the database ask one function, and
// no value, key or name ships.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { ieltsNamedBlock, testNamedBlock, stackedScores, printedOn } from '../../supabase/functions/coverage-sweep/d74-proof.ts'

const SQL = fs.readFileSync('supabase/tests/s2343_english_score_next_line.sql', 'utf8')
const CASES = JSON.parse(SQL.slice(SQL.indexOf('$cases$') + 7, SQL.lastIndexOf('$cases$')))
const BASE = JSON.parse(SQL.match(/v_base constant jsonb := '([^']+)'/)[1])
const MIG = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2343_english_score_next_line.sql')), 'utf8')
const show = (o, v) => [o, v.listening, v.reading, v.writing, v.speaking].join('/')

for (const c of CASES.filter((x) => !x.test)) test('the container reads as the database: ' + c.n, () => {
  const r = ieltsNamedBlock(c.t, { ielts_block: BASE })
  if (c.want === null) expect(r?.complete === true).toBe(false)
  else expect(r.complete ? show(r.overall, r) : 'held:' + r.overall).toBe(c.want)
  if (c.q) expect(r.quote).toBe(c.q)
  if (r) expect(printedOn(c.t, r.quote)).toBe(true)
})

for (const c of CASES.filter((x) => x.test)) test('one form for every test: ' + c.n, () => {
  const r = stackedScores(c.t, '([0-9]{1,3}(?:[.][05])?)(?!\\.?[0-9])', null, true, true, null)
  if (c.want === null) expect(r).toBe(null)
  else expect(r.complete ? show(r.overall, r.vals) : 'held:' + r.overall).toBe(c.want)
  const b = testNamedBlock(c.t, c.test, { labels: { [c.test]: '(?:PTE(?:\\s+Academic)?)' }, end_rx: '\\m(?:AAA|BBB)\\M' })
  if (c.want === null) expect(b?.complete === true).toBe(false)
  else expect(b.complete ? show(b.overall, b) : 'held:' + b.overall).toBe(c.want)
})

test('a test with no overall score needs its four skills once', () => {
  const four = 'Name\nReading\n350\nWriting\n350\nSpeaking\n350\nListening\n350\n', n = '([0-9]{1,3}(?:[.][05])?)(?!\\.?[0-9])'
  expect(stackedScores(four, n, null, true, false, null).complete).toBe(true)
  expect(stackedScores(four, n, null, true, true, null).complete).toBe(false)
})

test('both database readers ask the one function, and nothing but structure ships', () => {
  const edit = MIG.slice(MIG.indexOf('do $edit$'), MIG.indexOf('end $edit$'))
  expect(edit.match(/security\.english_stacked_scores_v1\(/g)?.length).toBe(2)
  expect(edit).toContain('is not found exactly once')
  expect(MIG).not.toMatch(/insert into|reader_rule_keys|reader_rule_set/)
  expect(MIG).toContain('revoke all on function security.english_stacked_scores_v1(text, text, text, text, boolean, jsonb) from public, anon, authenticated, service_role;')
  expect(MIG.replace(/--.*$/gm, '')).not.toMatch(/https?:|\.edu|universit(y|ies) of/i)
})
