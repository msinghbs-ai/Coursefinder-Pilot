// Guards: CF-247 s1843 (S1ENG-20261208-057 E1, COORD-20261208-465): English minimums are kept per band, never collapsed to the lowest band: D74 proves the four bands as printed, lowest_only holds bands that differ, per_band writes them, and on_filled compares the bands.
// CF-247 s1843. supabase/migrations/20261213291100_cf247_s1843_english_per_band.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const FILE = fs.readdirSync('supabase/migrations').find((f) => /_cf247_s1843_english_per_band\.sql$/.test(f))
const M = fs.readFileSync(`supabase/migrations/${FILE}`, 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('guarded edits on the live bodies; nothing dropped or deleted; the old on_filled check is retired', () => {
  expect(M).toMatch(/^-- Replaces: security\.d74_english_proofs_v1/m)
  expect(M).toMatch(/^-- Retires: security\.d74_english_on_filled_v1/m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  for (const md5 of ['273192a399cb93a7d7bfba0660ecac8f', '80f5ba11dd5164e49f033ad6bb5de430', '382be41595ed353f0c33b3860c0b988a']) expect(body).toContain(`<> '${md5}' then`)
  expect(body).toContain("'retiring', 'security.d74_english_on_filled_v2'")
})

test('the band detail rule accepts per_band; lowest_only never collapses bands that differ', () => {
  expect(body).toContain(`set allowed = '["lowest_only", "per_band"]'::jsonb`)
  expect(body).toContain("coalesce(cfg.band_detail,'') not in ('lowest_only','per_band') then 'ENGLISH_SOURCE_NOT_ALLOWED'")
  expect(body).toContain("when cfg.band_detail='lowest_only' and (select count(distinct x.v::numeric) from jsonb_each_text(e.components) x(k,v))>1 then 'IELTS_BANDS_DIFFER'")
  expect(body).toContain("'writing',(r.block->>'writing')::numeric")
})

test('on_filled and the batch use the bands the proof proved', () => {
  expect(body).toContain('r.component_scores = p_components')
  expect(body).toContain("'security.d74_english_on_filled_v2(cfg.on_filled,e.course_id,e.overall,e.components)'")
  expect(body).toContain('select p.* from security.d74_english_proofs_v2(p_provider,p_job,p_year) p')
  expect(body).toContain('count(distinct (p.overall,p.components)) readings')
  expect(body).toContain("'component_scores',coalesce(item.components,")
  expect(body).toContain('from security.d74_english_proofs_v2(p_provider, p_job, p_year) p')
})
