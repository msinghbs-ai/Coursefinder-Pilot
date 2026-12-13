// Guards: CF-247 course coverage: coverage model, schedule and governed read
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

// CF-247 complete coverage: every active Australian course has one state per attribute, rebuilt hourly and kept daily.
test('coverage model, schedule and governed read', () => {
  const m = fs.readFileSync('supabase/migrations-archive/20260929100000_cf247_course_coverage_statistics.sql', 'utf8')
  for (const s of ["'admitted'", "'in_review'", "'awaiting_l3'", "'not_on_page'", "'blocked'", "'page_found'", "'site_known'", "'no_website'", "'missing_l1'"]) expect(m).toContain(s)
  for (const a of ["'official_url'", "'provider_tuition'", "'english'", "'intakes'", "'registered_tuition'", "'duration'", "'campus'"]) expect(m).toContain(a)
  expect(m).toContain("cron.schedule('course-coverage-build','47 * * * *'")
  expect(m).toContain("security.current_role_rank()<1 then raise exception 'assigned CourseFinder role required'")
  expect(m).toContain("if p_operation in ('course_coverage','course_coverage_courses') then return security.admin_course_coverage_read(p_operation,p_args); end if;")
})

test('Course coverage is reachable from Coverage & completeness and uses the validated ordinal ramp', () => {
  const v = fs.readFileSync('src/ui-v1/CourseCoverageView.jsx', 'utf8')
  const nav = fs.readFileSync('src/nav-map.js', 'utf8')
  const main = fs.readFileSync('src/mature-main.jsx', 'utf8')
  // v2.15.107: Course coverage is the first tab of Coverage & completeness, inside the app shell; the old address still opens it.
  expect(nav).toContain("{ key: 'courses', label: 'Courses', min: 1 }")
  expect(nav).toContain("{ key: 'attributes', label: 'Attributes', min: 1 }")
  expect(nav).not.toContain("'course-coverage': { page: 'coverage', tab: 'courses' }")  // v7.2 PR-D D4 (9 Dec 2026): the old address is retired
  // CF-247 s1946 (UI-CoverageCompleteness): Courses is one screen; the stack moved into src/ui-v1/StudySearchCoverage/index.jsx, once each
  expect(main).toContain("<StudySearchCoverage rank={rank} onError={err}/>")
  const ssc = fs.readFileSync('src/ui-v1/StudySearchCoverage/index.jsx', 'utf8')
  for (const part of ['<CoverageTelemetry onError={onError}/>', '<PipelineEta onError={onError}/>', '<CompletenessTrend/>', '<LinkRefresh/>']) expect(ssc).toContain(part)
  // Decision 217: the attributes view, By area and Fee schedules share the Coverage country and university
  expect(main).toContain('<CoverageView view="attributes" onScope={setScope} belowFilters={({country,provider})=><FieldCoverage rank={rank} country={country} provider={provider}/>}/><details className="m-admin-advanced cov-by-area"><summary>By area: providers, courses, campuses and scholarships</summary><DomainReadiness rank={rank}/></details>{rank>=4&&<p className="sd-desc" data-attributes-moved>') // v2.15.157: approvals moved to Layer 4 › Attributes
  expect(main).not.toContain('Layer4Attributes') // v2.15.253: Layer 4 › Attributes retired; approvals on Providers › Onboarding and the Adapter builder
  expect(v).toContain("adminRead('course_coverage'")
  expect(v).toContain("adminRead('course_coverage_courses'")
  expect(v).toContain("states:['candidate','in_review','awaiting_l3','in_queue']") // v2.15.303: the fill queue is work in progress
  for (const [i, c] of ['#0d366b', '#1c5cab', '#2a78d6', '#5598e7', '#86b6ef'].entries()) { expect(v).toContain(`var(--color-ramp-${i + 1})`); expect(fs.readFileSync('src/ui-v1/tokens.css', 'utf8')).toContain(`--color-ramp-${i + 1}: ${c}`) } // s1075: the validated ramp lives in tokens.css
})
