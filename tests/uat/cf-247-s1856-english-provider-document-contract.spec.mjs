// Guards: CF-247 s1856 (S1ENG-20261208-057 E3, COORD-20261208-465): a university's own English document is an English source ("provider_document"): each "title(s) IELTS: ..." line is matched to a course by exact unique title only, proved with the same checks as a course page (bands as printed, year rule, on_filled), and written on request one IELTS row per course with a receipt; a title matching no course or more than one is held.
// CF-247 s1856. supabase/migrations/20261213293200_cf247_s1856_english_provider_document.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const FILE = fs.readdirSync('supabase/migrations').find((f) => /_cf247_s1856_english_provider_document\.sql$/.test(f))
const M = fs.readFileSync(`supabase/migrations/${FILE}`, 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping lines; nothing dropped or deleted; the source and the title words are reader rules', () => {
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain(`set allowed = '["course_page", "provider_document"]'::jsonb`)
  expect(body).toContain("('english', 'document_title_starts'")
})

test('exact unique title only; held when no course or more than one; the same checks as a page', () => {
  expect(body).toContain("when m.ids is null then 'DOCUMENT_TITLE_NOT_MATCHED'")
  expect(body).toContain("when cardinality(m.ids) > 1 then 'DOCUMENT_TITLE_NOT_UNIQUE'")
  expect(body).toContain("when not doc.own then 'DOCUMENT_NOT_OWN_SITE'")
  expect(body).toContain("when not (cfg.sources ? 'provider_document')")
  expect(body).toContain("when cfg.band_detail = 'lowest_only' and (select count(distinct c.v::numeric) from jsonb_each_text(m.comps) c(k, v)) > 1 then 'IELTS_BANDS_DIFFER'")
  expect(body).toContain('security.d74_english_on_filled_v2(cfg.on_filled, m.ids[1], m.ov, m.comps)')
})

test('written on request, one IELTS row per course, with a receipt in a D74 batch', () => {
  expect(body).toContain('create or replace function security.english_document_admit_v1(p_provider uuid, p_evidence uuid, p_year integer, p_limit integer)')
  expect(body).toContain("raise exception 'Platform Admin or the service required'")
  expect(body).toContain("'write', v_write")
  expect(body).toContain('return security.d74_batch_readback_v1(batch);')
})
