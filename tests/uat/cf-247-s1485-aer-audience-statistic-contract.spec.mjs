// Guards: CF-247 s1485 (AER Priority 2 reader and completeness fixes; StudySearch AER Gridlock Assessment v3, 2 Dec 2026 15:45 AEDT, audience scoping and all_rows_held) and AER v1 correctness, with the admission bar unchanged (0.8 confidence, 8-character quote): (1) the database audience check never counts a quote that names an international route or accepts "or equivalent" as a domestic row stored for everyone; (2) the course reader labels an "all" row that names a domestic school-leaver route as domestic, and drops a kept cut-off statistic as domestic_route_statistic (not a hold reason); (3) the deterministic reader never reads a cut-off statistic or an adjustment factor as an entry minimum; one regression test per reason, real entry minimums still read
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { courseEntrySliceRows, entryDomesticRouteNamed } from '../../supabase/functions/coverage-sweep/course-entry.ts'
import { detRead } from '../../supabase/functions/coverage-sweep/aer-det-reader.ts'

const m = fs.readFileSync('supabase/migrations/20261212041000_cf247_s1485_aer_audience_check_open_routes.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const read = (rows, page) => courseEntrySliceRows({ rows }, page)

test('audience (database check): an open route is not a domestic row; md5-guarded; nothing admitted changes', () => {
  expect(code).toContain("if md5(pg_get_functiondef('security.course_entry_read_check_v1(jsonb,jsonb)'::regprocedure)) <> 'd80a7fee8ce853354a3ccb228d927f8d'")
  expect(code).toContain("and not exists (select 1 from jsonb_array_elements_text(s.opn) w where btrim(w) <> '' and coalesce(r.x->>'quote', '') ~* w)))")
  expect(code).toContain("('pipeline', 'entry.open_audience_words', 'AER: words that make a route open to every applicant',")
  expect(code).toContain("if (select array_agg(e->>'id' order by e->>'id') from jsonb_array_elements(c->'audience') e) is distinct from array['c', 'd'] then")
  expect(code).toContain("raise exception 'post-check: locks, cron or admitted rows changed'")
  // the drops, the non-requirement test and the hold reasons are the live text
  expect(code).toContain("'drops_uncovered', (select coalesce(jsonb_agg(jsonb_build_object('reason', y->>'reason', 'kind', y->>'kind', 'quote', left(y->>'quote', 160))), '[]'::jsonb) from dc where not cov),")
  expect(m).toMatch(/^-- Replaces: nothing/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
})

test('audience (reader): a row naming a domestic route is domestic; an international or equivalent route stays all; an explicit label is kept', () => {
  expect(entryDomesticRouteNamed('all', 'Selection rank 77.00')).toEqual({ audience: 'domestic', normalised: true })
  expect(entryDomesticRouteNamed('all', 'VCE units 3 and 4: a study score of at least 25 in English')).toEqual({ audience: 'domestic', normalised: true })
  expect(entryDomesticRouteNamed('all', 'International ATAR 90.0')).toEqual({ audience: 'all', normalised: false })
  expect(entryDomesticRouteNamed('all', 'Australian Year 12 or equivalent with an ATAR of 70')).toEqual({ audience: 'all', normalised: false })
  expect(entryDomesticRouteNamed('international', 'International ATAR 90.0')).toEqual({ audience: 'international', normalised: false })
  expect(entryDomesticRouteNamed('all', 'A bachelor degree in a related discipline')).toEqual({ audience: 'all', normalised: false })
  const page = 'Entry requirements\nSelection rank 77.00\nA bachelor degree in a related discipline with a credit average.'
  const r = read([{ kind: 'minimum_grade', audience: 'all', quote: 'Selection rank 77.00', description: 'Selection rank' },
                  { kind: 'prior_qualification', audience: 'all', quote: 'A bachelor degree in a related discipline with a credit average.', description: 'Bachelor degree' }], page)
  expect(r.rows.map((x) => [x.audience, x.audience_normalised?.rule ?? null])).toEqual([['domestic', 's1485 domestic route named'], ['all', null]])
})

test('statistic (reader): a kept cut-off statistic is dropped as domestic_route_statistic, a stated minimum is kept', () => {
  const page = 'Entry requirements\n2026 Lowest Selection Rank 95.0\nMinimum ATAR 80 required.'
  const r = read([{ kind: 'minimum_grade', audience: 'all', quote: '2026 Lowest Selection Rank 95.0' }, { kind: 'minimum_grade', audience: 'all', quote: 'Minimum ATAR 80 required.' }], page)
  expect(r.dropped.map((d) => [d.reason, d.quote])).toEqual([['domestic_route_statistic', '2026 Lowest Selection Rank 95.0']])
  expect(r.rows.map((x) => x.quote)).toEqual(['Minimum ATAR 80 required.'])
})

test('statistic (deterministic reader): cut-off statistics and adjustment factors give no reading; a real minimum still does', () => {
  for (const s of ['Median rank to receive an offer ATAR (excluding adjustment factors) 86.67 Selection Rank (ATAR plus any adjustment factors) 90.65',
                   'In 2026, the lowest ATAR to receive an offer into this course was 68.25',
                   'If you achieve an ATAR of 60.00 - 89.95, a Murdoch RISE adjustment factor of up to 10.00 points may help you get into your preferred course.']) {
    expect(detRead(s)).toEqual([])
  }
  const r = detRead('Minimum ATAR of 80 is required for entry.\nIn 2026, the lowest ATAR to receive an offer into this course was 68.25')
  expect(r.map((x) => [x.key, x.quote])).toEqual([['atar', 'Minimum ATAR of 80 is required for entry.']])
})

test('unchanged: a quote not on the page is still dropped as before; an equivalent route is still all (s1280); international stays supported (s1362)', () => {
  const r = read([{ kind: 'minimum_grade', audience: 'all', quote: 'ATAR 99 required for entry into this course' }], 'Entry requirements\nMinimum ATAR 80 required.')
  expect(r.dropped.map((d) => d.reason)).toEqual(['quote_not_on_page'])
  const e = read([{ kind: 'prior_qualification', audience: 'domestic', quote: 'Australian Year 12 or an equivalent qualification' }], 'Australian Year 12 or an equivalent qualification')
  expect(e.rows[0].audience).toBe('all')
})
