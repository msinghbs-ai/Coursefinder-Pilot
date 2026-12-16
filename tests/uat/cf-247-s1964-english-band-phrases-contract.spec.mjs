// Guards: CF-247 s1964 Engine-EnglishBandPhrases (Platform Admin 15 Dec 2026, Programme Control #2733 "Approve both for implementation and PR only"; S2-English band-phrases #2723): an IELTS minimum stated for some bands is never applied to every band; a band named with no score read for it holds the block; mixed bands are never one lowest band; the every-band forms can be named by configuration (english.every_band_patterns); the TS reader and its SQL twin answer alike.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { readIelts } from '../../supabase/functions/coverage-sweep/ondemand.ts'
import { ieltsNamedBlock, englishChecks } from '../../supabase/functions/coverage-sweep/d74-proof.ts'

const MIG = fs.readFileSync('supabase/migrations/20261217171000_cf247_s1964_english_band_phrases.sql', 'utf8')
const CASES = JSON.parse(fs.readFileSync('tests/fixtures/s1964/band-cases.json', 'utf8'))
const cfg = JSON.parse(fs.readFileSync('tests/fixtures/s1964/config-values.json', 'utf8'))
const alt = (x) => '(' + x.join('|') + ')'

function snapshot(mode) {
  const base = { groups: [cfg.A_settings_only['english.ielts_band_group_patterns'][0]], conn: alt(['\\s*,\\s*(?:and\\s+)?', '\\s+and\\s+']) }
  if (mode !== 'today') { base.groups = cfg.A_settings_only['english.ielts_band_group_patterns']; base.conn = alt(cfg.A_settings_only['english.band_list_connectors']) }
  if (mode === 'all') base.every = cfg.B_after_engine_change['english.every_band_patterns']
  if (mode === 'superseded') base.every = cfg.B_superseded['english.every_band_patterns']
  const block = { ...base, skip_rx: alt(['Life Skills', 'UKVI General', 'General Training', 'One Skill', 'test', 'centre', 'preparation', 'course']), end_rx: '\\m(TOEFL|PTE|Pearson|Cambridge|Duolingo|OET|C1 Advanced|CAE)\\M' }
  const snap = { ielts_block: block, english: { year_sources: ['not_required'], sources: ['course_page'], band_detail: 'per_band', quote_len: [8, 400], overall_range: [4, 9], tests_rx: '\\m(IELTS)\\M',
    overall_rx: '(overall[[:space:]]+(score[[:space:]]+)?(of[[:space:]]+)?{n}(?![.0-9])|(^|[^.0-9]){n}[[:space:]]+overall\\M)', minimum_rx: '(no[[:space:]]+band([[:space:]]+score)?[[:space:]]+below[[:space:]]+{n}(?![.0-9])|minimum[[:space:]]+(score[[:space:]]+)?(of[[:space:]]+)?{n}[[:space:]]+in[[:space:]]+each)' } }
  return snap
}
function read(c, snap) {
  const s = (v) => `${v.listening}/${v.reading}/${v.writing}/${v.speaking}`
  const e = englishChecks({ ielts: readIelts(c.text), international_view: true }, c.text, 'https://example.test/c', 2027, snap)
  const k = e?.checks, ok = e && !e.why && k.overall_proved && k.minimum_proved && k.band_range && !k.block_incomplete && !k.excluded
  return ok ? s(e.components) : 'hold'
}
function run(mode) {
  const snap = snapshot(mode)
  const out = { wanted: 0, held: 0, wrong: [] }
  for (const c of CASES.filter((x) => x.test === 'IELTS')) {
    const got = read(c, snap)
    if (got === c.want) out.wanted++; else if (got === 'hold') out.held++; else out.wrong.push(`${c.id}: ${got} (want ${c.want})`)
  }
  return out
}

test('no wrong value: the 76 IELTS sentences (S2-English 27 and 1, S2-Reader 4, S3-Release-QA 4, the suite E 11, SR-7 10, the boundary suite 8, the digit fence 8, B7 3 and the score shape 11), with settings as today, with settings A, and with A and the save E B set (every_band_patterns)', () => {
  expect(CASES.filter((x) => x.test === 'IELTS').length).toBe(87)
  const today = run('today'), a = run('A'), all = run('all')
  expect(today.wrong).toEqual([])
  expect(a.wrong).toEqual([])
  expect(all.wrong).toEqual([])
  expect(today.wanted).toBe(65)
  expect(a.wanted).toBe(70)
  expect(all.wanted).toBe(86)
})

test('R-N5 must not pass: "minimum band score of N overall" is never every band with the save E B set; the superseded B set reads it wrong, so the case guards the values; R-N1b is a known gap that is held, never a value', () => {
  const byId = (id) => CASES.find((x) => x.id === id)
  for (const mode of ['today', 'A', 'all']) expect(read(byId('R-N5'), snapshot(mode))).toBe('hold')
  expect(read(byId('R-N5'), snapshot('superseded'))).toBe('6.5/6.5/6.5/6.5')
  expect(run('superseded').wrong).toEqual(['R-N5: 6.5/6.5/6.5/6.5 (want hold)'])
  for (const mode of ['today', 'A', 'all', 'superseded']) expect(read(byId('R-N1b'), snapshot(mode))).toBe('hold')
  expect(read(byId('R-P8'), snapshot('all'))).toBe('6.5/6.5/6.5/6.5')
  expect(run('all').held).toBe(1)
})

test('a band scored on the line straight after the block is never understated by an every-band value (QA3, QA12, and the built-in form QA2); a next line with no band score keeps it (QA9); a next line of another test is not read', () => {
  const byId = (id) => CASES.find((x) => x.id === id)
  for (const mode of ['today', 'A', 'all', 'superseded']) for (const id of ['QA-3', 'QA-12', 'QA-2', 'QA-N2']) expect(read(byId(id), snapshot(mode))).toBe('hold')
  expect(read(byId('QA-9'), snapshot('all'))).toBe('6/6/6/6')
  const snap = snapshot('all')
  for (const t of ['IELTS Academic overall 7.0 with no sub-band below 6.0\nTOEFL iBT 94 with Writing 22', 'IELTS Academic overall 7.0 with no sub-band below 6.0, TOEFL iBT 94\nWriting 22']) {
    const b = ieltsNamedBlock(t, snap)
    expect(b?.complete).toBe(true)
    expect([b.listening, b.reading, b.writing, b.speaking]).toEqual([6, 6, 6, 6])
  }
  expect(ieltsNamedBlock('IELTS Academic overall 7.0 with no band below 6.0\n7.0 in writing', snap)?.complete).not.toBe(true)
})

test('fail closed (S3-Release-QA 07:19 suite E, COORD-S1 08:21): the next line with words naming any band holds the every-band value, whatever the wording of its score; a band score later in the window holds it too; a genuine every-band minimum (E0) and a next line of another test (E6) keep it', () => {
  const byId = (id) => CASES.find((x) => x.id === id)
  const held = ['QA-E1', 'QA-E2', 'QA-E3', 'QA-E4', 'QA-E5', 'QA-E7', 'QA-E8', 'QA-E9', 'QA-E10']
  for (const mode of ['today', 'A', 'all', 'superseded']) for (const id of held) expect(read(byId(id), snapshot(mode))).toBe('hold')
  for (const id of ['QA-E0', 'QA-E6']) expect(read(byId(id), snapshot('all'))).toBe('6/6/6/6')
  const snap = snapshot('all')
  for (const id of held) expect(ieltsNamedBlock(byId(id).text, snap)?.complete).not.toBe(true)
  // a next line that names no band keeps the value (QA9, and a note about the results)
  expect(ieltsNamedBlock('IELTS Academic overall 7.0 with no sub-band below 6.0\nResults must be less than two years old.', snap)?.complete).toBe(true)
})

test('SR-7 (S2-Reader #3094, S3-Release-QA 09:19): a band named later in the same test, on the block line or below and before the next test, holds the every-band value even with no score; a sentence naming no band (SR-7h) and the next test on the same line (SR-7i) keep it', () => {
  const byId = (id) => CASES.find((x) => x.id === id)
  for (const mode of ['today', 'A', 'all', 'superseded']) for (const id of ['SR-7', 'SR-7b', 'SR-7c', 'SR-7d', 'SR-7e', 'SR-7f', 'SR-7g', 'SR-7j']) expect(read(byId(id), snapshot(mode))).toBe('hold')
  for (const id of ['SR-7h', 'SR-7i']) expect(read(byId(id), snapshot('all'))).toBe('6/6/6/6')
})

test('window fence (S3-Release-QA 10:19 B2 to B5, COORD-S1 10:41): a test only mentioned (in brackets, or with no score in its sentence) is no boundary, so a band named after it holds; the block test named again with a band after a clean boundary holds; a clean boundary keeps the value', () => {
  const byId = (id) => CASES.find((x) => x.id === id)
  for (const mode of ['today', 'A', 'all', 'superseded']) for (const id of ['QA-B2', 'QA-B3', 'QA-B4', 'QA-B5', 'QA-B8']) expect(read(byId(id), snapshot(mode))).toBe('hold')
  for (const id of ['QA-B6', 'QA-Bc2', 'QA-Bc5']) expect(read(byId(id), snapshot('all'))).toBe('6/6/6/6')
  expect(MIG).toContain('create or replace function security.english_later_band_holds_v1(p_after text, p_end_rx text, p_self text, p_flags text default')
  expect(MIG).toContain("       or security.english_later_band_holds_v1(wrest, end_rx, 'IELTS', '')")
  expect(MIG).toContain("       or security.english_later_band_holds_v1(wrest, nxt, p_test, 'i')")
})

test('digit fence (S3-Release-QA 11:19 D1 to D10): a year, a count, a footnote or a bracket after another test name is not that test score, so a band named after it holds; a round or square bracket opened earlier in the window makes the name a mention; scored PTE sentences and stanzas keep the value', () => {
  const byId = (id) => CASES.find((x) => x.id === id)
  for (const mode of ['today', 'A', 'all', 'superseded']) for (const id of ['QA-D1', 'QA-D2', 'QA-D3', 'QA-D4', 'QA-D5', 'QA-D10']) expect(read(byId(id), snapshot(mode))).toBe('hold')
  for (const id of ['QA-D7', 'QA-D8']) expect(read(byId(id), snapshot('all'))).toBe('6/6/6/6')
  expect(MIG).toContain("score_after_name constant text := '^(\\s+([A-Z][A-Za-z]*|i[A-Z]+))*")
})

test('B7 (S3-Release-QA 11:19; COORD-S1 11:41): the window fence reads to the end of the text, so a band named past the 400-character window, before another test\'s clean boundary, holds; a scored PTE stanza past the window and a text naming no band past it keep the value', () => {
  const byId = (id) => CASES.find((x) => x.id === id)
  for (const mode of ['today', 'A', 'all', 'superseded']) expect(read(byId('QA-B7'), snapshot(mode))).toBe('hold')
  expect(byId('QA-B7').text.indexOf('Writing')).toBeGreaterThan(400)
  for (const id of ['QA-B7c', 'QA-B7d']) expect(read(byId(id), snapshot('all'))).toBe('6/6/6/6')
  const src = fs.readFileSync('supabase/functions/coverage-sweep/d74-proof.ts', 'utf8'), mig = MIG
  expect(src).toContain('const windowRest = rest.slice(j + win.length)')
  expect(mig).toContain('wrest := substr(rest, at + length(win));')
  expect(mig).toContain('wrest := substr(t, pos + length(win));')
})

test('a minimum for some bands is never every band; a band named with no score holds; mixed bands are never one lowest band', () => {
  const snap = snapshot('all')
  const writingOnly = ieltsNamedBlock('IELTS Academic overall 6.5 with no band below 6.0 in writing', snap)
  expect(writingOnly?.complete).not.toBe(true)
  const every = ieltsNamedBlock('IELTS Academic overall 6.5 with no band below 6.0', snap)
  expect(every?.complete).toBe(true)
  expect([every.listening, every.reading, every.writing, every.speaking]).toEqual([6, 6, 6, 6])
  const r = readIelts('IELTS Academic overall 6.5 with no band below 6.0 in writing')
  expect(r?.lowest_band ?? null).toBeNull()
  const mixed = englishChecks({ ielts: { overall: 6.5, lowest_band: 6, bands: { listening: 6, reading: 6, writing: 7, speaking: 6 }, quote: 'IELTS overall 6.5' }, international_view: true }, null, 'https://example.test/c', 2027, snap)
  expect(mixed?.source).not.toBe('reader')
})

test('the migration: guarded on the reviewed bodies, the new rule key holds no value, the proof twin and the build declaration are there, no catalogue value', () => {
  for (const md5 of ['2cf6d5d10769f25ffe5d4a88cf6bc887', '4fd078b360f5ac06769c43aca4d63df3', '78898045c5d486031502c8ece7748f72', 'ecc24b969e5624a35db68ccb46c98c9c']) expect(MIG).toContain(`<> '${md5}' then raise exception`)
  expect(MIG).toContain("values ('english', 'every_band_patterns',")
  expect(MIG).not.toMatch(/insert into pipeline\.reader_rules\b/)
  expect(MIG).toContain("'every', case when jsonb_typeof(security.reader_rule_v1(null, 'english', 'every_band_patterns', null)) = 'array'")
  expect((MIG.match(/'every', case when jsonb_typeof/g) || []).length).toBe(2)  // block rules and the proof snapshot
  expect(MIG).toContain("s1964: mixed bands are never one lowest band")
  expect(MIG).toContain("while next_line <= coalesce(array_length(lines, 1), 0) and lines[next_line] !~ '\\S' loop next_line := next_line + 1; end loop;")
  // PTE, TOEFL iBT and OET (S2-English 06:47, X1 to X4): the same rule in security.english_test_named_block_v1
  expect(MIG).toContain("cont := regexp_replace(cont, '^[^\\n]*(\\n\\s*)?', '');  -- from the next line with words")
  expect(MIG).toContain("       or nextp ~* ('\\m' || comp || '\\M')")
  expect(MIG).toContain("cont := case when not tail_ended and next_line <= coalesce(array_length(lines, 1), 0) then lines[next_line] else '' end;")
  expect(MIG).toContain("       or cont ~* ('\\m' || comp || '\\M')")
  expect(MIG).toContain("       or tail ~* ('\\m' || comp || '\\M')")
  expect(MIG).toContain("       or after_win ~* ('\\m' || comp || '\\M')")
  expect(MIG).toContain("       or tailp ~* ('\\m' || comp || '\\M')")
  expect(MIG).toContain("       or after_win ~* ('\\m' || comp || '\\M[^\\n]*' || b || '|' || b || '[^\\n]*\\m' || comp || '\\M') then uniform := null; end if;")
  expect(MIG).toContain("perform security.d74_build_declare_v1('s1964 Engine-EnglishBandPhrases release: declares its own security.d74_* bodies; key kept', false);")
  expect(MIG).toContain("raise exception 's1964: build drift holds bodies this release did not change: %'")
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(MIG).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema)\b|\bdelete\s+from\b|cron\.schedule/i)
  expect(MIG).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b/)
})

test('score shape (S3-Release-QA 13:19 S1 to S4, S10): a number after another test name that runs on into a unit, a count, a range or a negation is no score, so the band after it holds; the scored controls keep the value', () => {
  const byId = (id) => CASES.find((x) => x.id === id)
  for (const id of ['QA-S1', 'QA-S2', 'QA-S3', 'QA-S4', 'QA-S10', 'QA-H1', 'QA-H2', 'QA-H3', 'QA-H4', 'QA-H5', 'QA-H6']) for (const mode of ['today', 'A', 'all']) expect(read(byId(id), snapshot(mode))).toBe('hold')
  for (const id of ['QA-D7', 'QA-D8', 'QA-B6', 'QA-Bc2', 'QA-Bc5', 'SR-7i', 'QA-E6']) expect(read(byId(id), snapshot('all'))).toBe('6/6/6/6')
  expect(MIG).toContain("(?=\\s*($|[.;]|([,(]\\s*)?(with|overall|minimum|min|[Ll]istening|[Rr]eading|[Ww]riting|[Ss]peaking)([^A-Za-z]|$)))';")
})
