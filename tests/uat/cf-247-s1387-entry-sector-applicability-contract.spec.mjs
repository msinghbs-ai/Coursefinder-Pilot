// Guards: CF-247 s1387 (PC-20261129-1803-RESUME and PC-20261129-1904-DW11): a provider entry row whose study-level label names a sector applies only to a course whose own address proves that sector by a printed code; an unproven course matched by rows of two sectors gets neither (contact the provider); a title is never used; rows with no sector label, course overrides and course rows unchanged; consumer API shape unchanged
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261201213000_cf247_s1387_entry_sector_applicability.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const fx = JSON.parse(fs.readFileSync('tests/fixtures/entry-sector/tafensw-dw11.json', 'utf8'))

// the shipped setting value, read from the migration (SQL string literal, '' is ')
const signals = JSON.parse(m.match(/\n\s*'(\[".*?"\])'::jsonb,/)[1].replace(/''/g, "'"))
const rules = signals.map((s) => s.match(/^([a-z]+):(label|code):(.*)$/)).map(([, sector, kind, pat]) => ({
  sector, kind, re: new RegExp(pat.replace(/\\m/g, '\\b').replace(/\\M/g, '\\b'), 'i'),
}))
const one = (hits) => (new Set(hits).size === 1 ? hits[0] : null)
const labelSector = (label) => one(rules.filter((r) => r.kind === 'label' && r.re.test(label)).map((r) => r.sector))
const courseSector = (c) => one([c.course_url, ...c.evidence_urls].filter(Boolean)
  .flatMap((u) => rules.filter((r) => r.kind === 'code' && r.re.test(u)).map((r) => r.sector)))

test('the setting names VET and higher education by label, and by a code printed at the end of the course address', () => {
  expect(code).toContain("'pipeline', 'entry.sector_signals', 'Entry resolution: sector signals'")
  expect(code).toContain("'Entry requirements', 'security.entry_label_sector_v1, security.course_sector_v1, security.entry_resolve_v1'")
  expect(code).toContain('on conflict (toolset_key, key) do nothing;')
  expect(labelSector('Vocational Education and Training (Certificate, Diploma and Advanced Diploma)')).toBe('vet')
  expect(labelSector('Higher Education (Diploma, Bachelor and Associate Degree)')).toBe('he')
  expect(labelSector('Year 10 equivalent')).toBe(null)
  expect(labelSector('Diploma')).toBe(null)
})

test('retained TAFE NSW fixture: each course sector comes from its own printed code; package, missing or conflicting codes prove nothing', () => {
  for (const c of fx.courses) expect([c.cricos, courseSector(c)]).toEqual([c.cricos, fx.expected.sector[c.cricos]])
  const ue = fx.courses.find((c) => c.cricos === '103400E')
  expect(courseSector({ ...ue, evidence_urls: [...ue.evidence_urls, 'https://www.tafensw.edu.au/international/courses/x--HE29999'] })).toBe(null)
  // same title, different sector: Diploma of Business HE20612 is HE; the BSB50120 package page prints no code
  expect(fx.courses.filter((c) => /business/.test(c.course_url || c.evidence_urls[0] || '')).map(courseSector).sort()).toEqual(['he', null].sort())
})

test('the resolver keeps the sector check to provider rows (rules 3 and 4) and says why when the sector is not shown', () => {
  expect(code).toContain("if md5(pg_get_functiondef('security.entry_resolve_v1(uuid,text)'::regprocedure)) <> '69bbc05f650191954a22af09c0c85c74' then")
  expect(code).toContain('v_sector := security.course_sector_v1(c.id);')
  expect(code).toContain("v_want := coalesce(v_sector, case when coalesce(cardinality(v_sectors), 0) > 1 then '-' end);")
  expect(code).toContain('and (i = 2 or security.entry_label_sector_v1(m.level_label) is null')
  expect(code).toContain("or security.entry_label_sector_v1(m.level_label) = coalesce(v_want, security.entry_label_sector_v1(m.level_label)));")
  expect(code).toContain("then 'The provider publishes separate rows by sector for this level, and the course''s sector is not shown.'")
  // a title is never read; nothing course-, provider- or country-specific; no consumer API object; nothing dropped
  expect(code).not.toMatch(/canonical_title|display_title|430a7fd4|107756M|'CN'/)
  expect(code).not.toMatch(/create or replace function (public\.website_|public\.zoho_|api\.)/i)
  expect(code).not.toMatch(/\b(drop|delete from|truncate)\b/i)
  expect(m).toMatch(/^-- Replaces: security\.entry_resolve_v1/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
})

test('stale, superseded and shared evidence prove no sector; a course with two sector codes is unproven', () => {
  expect(code).toContain('and (e.valid_to is null or e.valid_to > now())')
  expect(code).toContain('and not exists (select 1 from pipeline.evidence_artifacts n where n.supersedes_evidence_id = e.id)')
  expect(code).toContain('where lower(o.source_url) = lower(u.a) and o.entity_id <> p_course)')
  expect(code).toContain("o.id <> p_course and lower(o.course_url) = lower(u.a)")
  expect(code).toContain('select case when count(distinct s.sector) = 1 then min(s.sector) end from own join s on own.a ~* s.pat')
  expect(code).toContain('revoke all on function security.entry_label_sector_v1(text) from public, anon, authenticated;')
  expect(code).toContain('revoke all on function security.course_sector_v1(uuid) from public, anon, authenticated;')
  expect(Object.keys(fx.expected.negatives).sort()).toEqual(['existing_shared_page', 'misbound_shared_page', 'sector_conflict', 'stale_expired', 'stale_superseded', 'unaffected_provider'])
  expect(fx.expected.proven_diplomas).toEqual({ he: 4, vet: 7, unproven: 29 })
})

test('qualified outcome on the retained run: HE 70% only for HE diplomas, VET 60% only for VET, nothing for unproven diplomas', () => {
  expect(fx.source.content_hash).toBe('1a8a091db4e13d03afebad6cca5f26209ded1afd2a7e3092933253eaf0a164f8')
  expect(fx.rows).toHaveLength(129)
  const cn = (sector) => fx.rows.filter((r) => r.cc === 'CN' && r.status === 'active' && labelSector(r.level_label) === sector).map((r) => r.min)
  expect(cn('he')).toEqual(['70% average'])
  expect(cn('vet')).toEqual(['60% average'])
  expect(fx.expected.CN['107756M']).toEqual(['HE', '70% average'])
  expect(fx.expected.CN['103400E']).toEqual(['VET', '60% average'])
  expect(fx.expected.CN['108791M']).toEqual(['contact_provider'])
  expect(fx.expected.provider_wide).toMatchObject({ changed_levels: ['diploma'], both_sectors_after: 0 })
  expect(fx.expected.year10_served).toBe(0)
})
