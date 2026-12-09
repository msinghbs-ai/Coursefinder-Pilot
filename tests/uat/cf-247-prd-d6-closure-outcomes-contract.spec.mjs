// Guards: v7.2 PR-D D6 (Platform Admin 9 Dec 2026 17:45, PR-D approved by name; PR-A item A10; Rule 0 item 8: one recorded outcome for every course and field): where a course field has no value, the Portal's Course details show its settled recorded outcome ("2027 fee not yet published", "Not offered (under review)", "Not for international students", "Not stated on the university's page") with its source document, never work still in progress; the Admin's Course detail shows every recorded outcome, settled or not, with the reason and source
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { outcomeText, outcomesFor } from '../../portal/src/lib/courseDetailFormat.js'
import { withPortal } from './support/portal-mock.mjs'

const read = (p) => fs.readFileSync(p, 'utf8')
const P = read('supabase/migrations/20261214040200_cf247_prd_d1_d6_course_detail_printed_fee_and_outcomes.sql')
const A = read('supabase/migrations/20261214040300_cf247_prd_d6_admin_course_field_outcomes.sql')

test('the words: each closure outcome in plain words; an outcome with no Portal words shows the label the platform holds', () => {
  expect(outcomeText({ outcome: 'not_published_for_year', year: 2027 })).toBe('2027 fee not yet published')
  expect(outcomeText({ outcome: 'not_offered' })).toBe('Not offered (under review)')
  expect(outcomeText({ outcome: 'not_for_international' })).toBe('Not for international students')
  expect(outcomeText({ outcome: 'online_only_own_page' })).toBe('Not for international students (under review)')
  expect(outcomesFor([{ field: 'official_url', outcome: 'not_offered' }, { field: 'international', outcome: 'online_only_own_page' }], 'course').map((o) => o.text)).toEqual(['Not offered (under review)', 'Not for international students (under review)'])
  expect(outcomeText({ outcome: 'not_on_this_page' })).toBe("Not stated on the university's page")
  expect(outcomeText({ outcome: 'explicitly_not_stated' })).toBe("Not stated on the university's page")
  expect(outcomeText({ outcome: 'a_new_class', label: 'A new class (from the database)' })).toBe('A new class (from the database)')
  const rows = [{ field: 'fees', outcome: 'not_published_for_year', year: 2027, source_url: 'https://example.test/fees-2027.pdf' }, { field: 'intakes', outcome: 'not_on_this_page' }, { field: 'duration', outcome: 'not_on_this_page' }]
  expect(outcomesFor(rows, 'fees')).toEqual([expect.objectContaining({ field: 'Fees', text: '2027 fee not yet published', url: 'https://example.test/fees-2027.pdf' })])
  expect(outcomesFor(rows, 'intakes')).toHaveLength(1)
  expect(outcomesFor(rows, 'overview').map((o) => o.field)).toEqual(['Duration'])
})

test('the Portal read: settled outcomes only, labels from the database, the year from the row or the reporting year, the source document', () => {
  expect(P).toContain("'field_outcomes', (select coalesce(jsonb_agg(o.v order by o.v->>'field', o.v->>'outcome'), '[]'::jsonb) from (")
  expect(P).toContain("select jsonb_build_object('field', a.field, 'outcome', a.absence_class, 'label', k.label,")
  expect(P).toContain("and (k.verified_negative or a.absence_class in ('not_published_for_year', 'not_offered', 'not_for_international'))")
  expect(P).toContain("where a.course_id = r.id and a.resolved_at is null and k.active")
  expect(P).toContain("left join pipeline.evidence_artifacts e on e.id = a.evidence_id")
  expect(P).toContain("then extract(year from v_today)::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int end)")
  expect(P).toContain("'year', coalesce(nullif(to_jsonb(a)->>'reporting_year', '')::int,")  // PR-A A10's column, read from the row as a whole
  // the two closure items PR-A A10 raises in Layer 4 (not offered; online only on its own page), marked under review
  expect(P).toContain("where x.entity = 'course' and x.entity_key = r.id::text and x.state = 'raised'")
  expect(P).toContain("and x.reason_code in ('not_offered', 'online_only_own_page')) o),")
  expect(A).toContain("and x.reason_code in ('not_offered', 'online_only_own_page')) o));")
})

test('the Admin read: Curator and above, read only, every open outcome with whether it is settled, its reason and its source', () => {
  expect(A).toContain('create or replace function public.admin_course_field_outcomes_v1(p_course_id uuid)')
  expect(A).toContain("if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then")
  expect(A).toContain("stable security definer")
  expect(A).toContain("'settled', (k.verified_negative or a.absence_class in ('not_published_for_year', 'not_offered', 'not_for_international'))")
  expect(A).toContain("revoke all on function public.admin_course_field_outcomes_v1(uuid) from public, anon;")
  expect(A).toMatch(/^comment on function public\.admin_course_field_outcomes_v1/m)
  expect(A).not.toMatch(/^\s*(drop|delete|truncate|insert)\b/im)
  const ui = read('src/CourseFieldOutcomes.jsx')
  expect(ui).toContain("supabase.rpc('admin_course_field_outcomes_v1',{p_course_id:courseId})")
  expect(ui).toContain('data-course-outcomes')
  expect(read('src/CourseDetailPolish.jsx')).toContain('<CourseFieldOutcomes courseId={data.id}/>')
})

test('mocked browser: Course details say "2027 fee not yet published" with its source, and a field the course holds shows no outcome', async ({ page }) => {
  test.setTimeout(120_000)
  const id = '33333333-3333-4333-8333-333333333333'
  const card = { course_id: id, title: 'Diploma of Nursing', provider_name: 'Example Institute (synthetic)', level: 'Diploma', city: 'SYDNEY', state_code: 'NSW', duration_value: 18, duration_unit: 'months',
    fee: null, regulator: { scheme: 'cricos', label: 'CRICOS', code: '000000A' }, intakes: [], course_url: 'https://example.test/c' }
  await withPortal(page, {
    portal_course_search_v2: { understood: [], unresolved: [], exact: [card], exact_total: 1, alternatives: [], alternatives_total: 0, alternative_groups: [], statement: '1 course.', sort: 'best', sorts: ['best'], removed_kinds: [], total: 1 },
    portal_course_detail_v1: { course_id: id, title: 'Diploma of Nursing', provider: { id: 'p1', name: 'Example Institute (synthetic)', country_code: 'AU' }, level: { code: 'diploma', name: 'Diploma' },
      duration_value: 18, duration_unit: 'months', primary_fee: null, fees: [], campuses: [], intakes: [], entry_requirements: [], english_requirements: [], career_outcomes: [], entry_matrix: [],
      field_outcomes: [
        { field: 'fees', outcome: 'not_published_for_year', label: 'Not in the university\'s own list for the year', year: 2027, source_url: 'https://example.test/fees-2027.pdf', recorded_at: '2026-12-09T01:00:00Z' },
        { field: 'english', outcome: 'not_on_this_page', label: 'Not on this page', source_url: 'https://example.test/course', recorded_at: '2026-12-08T01:00:00Z' },
        { field: 'duration', outcome: 'not_on_this_page', label: 'Not on this page', source_url: 'https://example.test/course' },
        { field: 'official_url', outcome: 'not_offered', label: null, under_review: true, source_url: 'https://example.test/finder' }] },
    portal_course_scholarships_v1: { provider_total: 0, total: 0, shown: 0, items: [] },
  }, async (base) => {
    await page.goto(`${base}/#/courses?q=nursing`)
    await page.getByRole('button', { name: 'Course details' }).first().click({ timeout: 30_000 })
    const fee = page.locator('[data-outcome="not_published_for_year"]')
    await expect(fee).toContainText('2027 fee not yet published', { timeout: 20_000 })
    await expect(fee.getByRole('link', { name: 'Source document' })).toHaveAttribute('href', 'https://example.test/fees-2027.pdf')
    await expect(page.getByText('Annual tuition fee: Not recorded')).toHaveCount(0)
    await expect(page.locator('[data-outcome="not_on_this_page"]').first()).toContainText("Not stated on the university's page")
    await expect(page.getByText('Not held, and why')).toHaveCount(0)  // the duration is held, so its outcome is not shown
    await expect(page.locator('[data-course-outcome] [data-outcome="not_offered"]')).toContainText('Not offered (under review)')
  })
})
