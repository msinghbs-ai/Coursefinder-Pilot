// Guards: CF-247 s1501 (Platform Admin 1 Dec 2026 12:06 AEDT, option b, DW-32.N1): native module native-l3-course-page — a bound course page's linked
// entry-requirements page is read once directly ($0, robots.txt) and by the production course-entry reader (data collection denied), submitted only by its
// registered caller through security.native_intake_submit_v1, proved again by the intake verifier, decided by a person in Layer 4.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { entryLinkOf, codeLineOf } from '../../supabase/functions/coverage-sweep/native-course.ts'

const MIG = fs.readFileSync('supabase/migrations/20261210050000_cf247_s1501_native_l3_course_page.sql', 'utf8')
const IX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
const mode = IX.slice(IX.indexOf('if (mode === "native_l3_course_read")'), IX.indexOf('if (mode === "intake_verify")'))

test('s1501: the link is the course site\'s entry-requirements page, never another site or the page itself', () => {
  const html = '<a href="/courses/x/">Entry requirements</a><a href="https://other.edu.au/entry-requirements/">Entry requirements</a>' +
    '<a href="/students/admission-information/">Admission information</a><p>To view our Entry Requirements, <a href="https://aih.edu.au/students/entry-requirements/">click here</a>.</p>'
  expect(entryLinkOf(html, 'https://aih.edu.au/courses/x/')).toBe('https://aih.edu.au/students/entry-requirements/')
  expect(entryLinkOf('<a href="/about/">About us</a>', 'https://aih.edu.au/courses/x/')).toBeNull()
  expect(codeLineOf('Intro\nCRICOS Course Code: 083130C | Duration 2 years\n', '083130C')).toBe('CRICOS Course Code: 083130C | Duration 2 years')
  expect(codeLineOf('no code here', '083130C')).toBeNull()
})

test('s1501: the worker reads once directly, within the native budget, through the approved course-entry reader', () => {
  expect(mode).toContain('const d = await readDirect(link);')
  expect((mode.match(/readDirect\(/g) || []).length).toBe(1)
  expect(mode).not.toMatch(/fcx\.|firecrawl/i)
  expect(mode).toContain('await rpc("svc_native_l3_budget_v1", {})')
  expect(mode).toContain('HELD:BUDGET_GATE')
  expect(mode).toContain('service: "course_entry_requirements", source: "native_l3"')
  expect(mode).toContain('courseEntryRequest(model, courseEntryUser(')
  expect(mode).toContain('stripHiddenContent(html)')  // s1503: the held copy or the one direct read
  expect(mode).toContain('rpc("svc_native_l3_course_read_v1"')
  expect(mode).not.toContain('native_intake_submit_v1')
  expect(fs.readFileSync('supabase/functions/coverage-sweep/course-entry.ts', 'utf8')).toContain('data_collection: "deny"')
})

test('s1501: only the registered caller submits; the record step takes the linked page only for this module', () => {
  expect(MIG).toContain("security.native_intake_submit_v1('native-l3-course-page'")
  expect(MIG).toContain("revoke all on function security.native_l3_course_page_v1() from public, anon, authenticated, service_role;")
  expect(MIG).toContain("values ('native-l3-course-page', 'l3', 'security.native_l3_course_page_v1()', array['aer'], true, 'S1-Build',")
  expect(MIG).toContain("i.submitter = 'native-l3-course-page' and r.course_id = i.course_id and r.status = 'read'")
  expect(MIG).toContain("'51050a246c6fa607ae88cbb67d675e60'")
  expect(MIG).toContain("or security.native_l3_course_link_v1(i.id, g.url, q.p->>''final_url''))")
  expect(MIG).toContain("'scope', 'exact_course'")
  expect(MIG).toMatch(/-- Replaces: .+\n-- Retires: nothing/)
  expect(MIG).not.toMatch(/\bcron\.schedule\(/)
  expect(MIG).not.toMatch(/^\s*(drop|delete)\b/im)
})
