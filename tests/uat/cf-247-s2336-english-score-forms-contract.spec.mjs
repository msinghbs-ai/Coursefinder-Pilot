// Guards: CF-247 s2336, six printed forms of an English score (COORD-S1 releases 558, 559 and 566): the container answers the same invented sentences as the database, the new words are
// read only where a rule names them, and the migration holds no value.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { ieltsNamedBlock, laterBandHolds, printedOn, maskSpeakers, showSpeakers, bandAliases } from '../../supabase/functions/coverage-sweep/d74-proof.ts'

const SQL = fs.readFileSync('supabase/tests/s2336_english_score_forms.sql', 'utf8')
const CASES = JSON.parse(SQL.slice(SQL.indexOf('$cases$') + 7, SQL.lastIndexOf('$cases$')))
const BASE = JSON.parse(SQL.match(/v_base constant jsonb := '([^']+)'/)[1])
const MIG = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2336_english_score_forms.sql')), 'utf8')

for (const c of CASES) test('the container reads as the database: ' + c.n, () => {
  const r = ieltsNamedBlock(c.t, { ielts_block: { ...BASE, ...c.r } })
  const got = r == null ? null : r.complete ? [r.overall, r.listening, r.reading, r.writing, r.speaking].join('/') : 'held:' + r.overall
  if (c.want === null) expect(r?.complete === true).toBe(false)
  else expect(got).toBe(c.want)
  if (c.q) expect(r.quote).toBe(c.q)
  if (r) expect(printedOn(c.t, r.quote)).toBe(true)
})

test('a letter put aside comes back, and nothing else moves', () => {
  for (const x of ['non-English-speaking and English\u2013Speaking, ENGLISH-SPEAKING; speaking 6.0', 'English speaking', 'listening-speaking 6.0']) {
    expect(maskSpeakers(x).length).toBe(x.length); expect(showSpeakers(maskSpeakers(x))).toBe(x)
  }
  expect(maskSpeakers('speaking 6.0, listening-speaking')).toBe('speaking 6.0, listening-speaking')
  expect(laterBandHolds(' for English-speaking countries', null, 'IELTS')).toBe(false)
  expect(laterBandHolds(' for speaking', null, 'IELTS')).toBe(true)
})

test('another word counts as a band only beside a score', () => {
  expect(bandAliases('written work; written 7.0; 6.5 in the written part', { written: 'writing' })).toBe('written work; writing 7.0; 6.5 in the writing part')
  expect(bandAliases('written 7.0', null)).toBe('written 7.0')
})

test('the migration checks each function before and after, and holds no value and no name', () => {
  const sigs = (a) => [...MIG.slice(MIG.indexOf(`do $${a}$`), MIG.indexOf(`end $${a}$`)).matchAll(/\('(security\.[a-z0-9_]+\([^']*\))', '([0-9a-f]{32})'\)/g)].map((m) => [m[1], m[2]])
  expect(sigs('pre').length).toBe(7)
  expect(sigs('post').map((x) => x[0])).toEqual(sigs('pre').map((x) => x[0]))
  for (const [i, x] of sigs('post').entries()) expect(x[1]).not.toBe(sigs('pre')[i][1])
  const edit = MIG.slice(MIG.indexOf('do $edit$'), MIG.indexOf('end $edit$'))
  for (const [sig] of sigs('pre')) expect(edit).toContain(`('${sig}'`)
  expect(edit).toContain('is not found exactly once')
  expect(MIG).toContain('a new key holds a value')
  expect(MIG).not.toMatch(/insert into pipeline\.reader_rules\b/)
  expect(MIG.replace(/--.*$/gm, '')).not.toMatch(/https?:|\.edu|universit(y|ies) of/i)
})

test('a rules object carries a new part only where its key is set', () => {
  expect(MIG).toContain("jsonb_object_agg(x.part, x.v) filter (where x.v is not null), '{}'::jsonb)")
  expect((MIG.match(/security\.english_block_forms_v1\(p_provider(, p_mapping)?\)/g) || []).length).toBe(4)
  for (const f of ['english_speakers_masked_v1(text)', 'english_speakers_shown_v1(text)', 'english_band_aliases_v1(text,jsonb)', 'english_block_forms_v1(uuid,jsonb)']) expect(MIG).toContain(`'security.${f}'`)
})
