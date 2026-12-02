// Guards: CF-247 s1486 (Platform Admin 2 Dec 2026 17:55 AEDT, feedback FB-7.C05-05: the UTS 084256C course link opens the domestic page): a served official course link on a provider site listed in the setting course_link.international_views is in that provider's international view, in the search projection (Website, Zoho, Portal search detail) and the Portal course drawer; the stored link, its identity matching, locks and the frozen consumer API are unchanged
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261212043000_cf247_s1486_course_link_international_view.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('the view is a setting (G2): one row per provider whose own site publishes its international view, not a value in the function; Swinburne not guessed', () => {
  expect(code).toContain(`'list', '["www.uts.edu.au|/courses/|student=international&type=international", "www.uow.edu.au|/study/courses/|students=international", "study.unimelb.edu.au|/find/courses/|residency=international", "www.wgtn.ac.nz|/explore/|international=true", "www.acu.edu.au|/course/|type=International"]'::jsonb,`)
  expect(code).not.toMatch(/"www\.swinburne\.edu\.au\|/)
  expect(code).toContain("raise exception 'post-check: a provider view is not as seeded';")
  expect(code).toContain("from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'course_link.international_views'), '[]'::jsonb)) r")
  const fn = code.slice(code.indexOf('create or replace function security.course_link_international_view_v1'), code.indexOf('comment on function security.course_link_international_view_v1'))
  expect(fn).not.toMatch(/uts|unimelb|uow|wgtn|acu|student=|residency=/i)
})

test('served, not stored: the projection and the Portal drawer read the link through the view; no stored link is written', () => {
  expect(code).toContain("v_new := replace(v_def, 'then lk.url end as official_course_url', 'then security.course_link_international_view_v1(lk.url) end as official_course_url');")
  expect(code).toContain("'search.refresh_course_enrichment_core_v1(boolean)'::regprocedure, 'search.refresh_course_enrichment_core_scoped_v1(uuid[],boolean)'::regprocedure")
  expect(code).toContain("v_new := replace(replace(v_def, '''course_url'', coalesce(', '''course_url'', security.course_link_international_view_v1(coalesce('),")
  expect(code).not.toMatch(/update\s+catalogue\.course_links/i)
  expect(code).toContain("raise exception 'post-check: a stored link changed'")
})

test('md5-guarded live definitions, one-place replacements, and the behaviour the post-check proves', () => {
  for (const h of ['04fa25d82c373de08767d5573d4caabc', 'a5fcde5f7574d21fe118b03c82599ca6', '85d01089792c4df7010002ffc7b87df0']) expect(code).toContain(`'${h}'`)
  expect(code).toContain("does not hold the official_course_url line once")
  expect(code).toContain("raise exception 'post-check: view added twice'")
  expect(code).toContain("raise exception 'post-check: fragment not kept'")
  expect(code).toContain("raise exception 'post-check: an address outside the setting changed'")
  expect(code).toContain("'''course_url'', security\\.course_link_international_view_v1\\(coalesce\\(', 'g')) <> 1 then")
  expect(code).toContain("raise exception 'post-check: consumer API drift %'")
  expect(code).toContain("raise exception 'post-check: the Website does not serve the UTS international view: %'")
  expect(code).toContain("select search.refresh_course_enrichment_core_scoped_v1(array(select l.course_id from catalogue.course_links l")
  expect(m).toMatch(/^-- Replaces: nothing/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
})
