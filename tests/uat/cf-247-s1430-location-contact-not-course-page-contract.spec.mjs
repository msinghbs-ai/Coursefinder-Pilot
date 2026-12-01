// Guards: CF-247 s1430 (PC-20261130-0201-OUTCOME DW05): a provider's location or contact page is never a course page; the existing setting pages.not_course_patterns (trigger coverage_page_refused_host) refuses it in every binding lane, and a page read with an identity, set by hand or locked is never changed
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261208051000_cf247_s1430_location_contact_not_course_page.sql'), 'utf8')

// The three patterns exactly as the migration adds them (SQL string literals, regular expressions, case ignored)
const pats = [...mig.matchAll(/^\s+\('(\/[^']+)'\)[,;]$/gm)].map((m) => m[1])
const refused = (url) => pats.some((p) => new RegExp(p, 'i').test(url))

test('the rule is the existing setting and trigger, with no binder code, job or schema change', () => {
  expect(pats).toHaveLength(3)
  expect(mig).toContain("key = 'pages.not_course_patterns'")
  expect(mig).toContain("tgname = 'coverage_page_refused_host'")
  expect(mig).toMatch(/v_before \|\| coalesce\(\(select jsonb_agg\(p order by p\) from s1430_patterns where not \(v_before \? p\)\)/)
  expect(mig).not.toMatch(/create (or replace )?function|cron\.schedule|create table (?!s1430_)|alter table|^\s*drop |delete from|grant /im)
  expect(mig).toMatch(/-- Replaces: .+\n-- Retires: nothing/)
})

test('location and contact pages are refused (regression: Academy of Diving 3887 / 2235, Xceed, WCE)', () => {
  for (const u of [
    'https://www.academyofdiving.ac.nz/location.php?id=1',
    'https://academyofdiving.ac.nz/location.php?id=22',
    'https://academyofdiving.ac.nz/location.php?id=26',
    'https://academyofdiving.ac.nz/p-locat.php?id=18',
    'https://www.xceedtraining.com.au/contact',
    'https://www.wce.edu.au/contact-layout-1/',
    'https://ebe.ac.nz/contact-us/',
    'https://www.aspire2education.ac.nz/campus-locations',
    'https://www.whitireia.ac.nz/about-us/contact-information',
    'https://example.edu.au/find-us',
  ]) expect(refused(u), u).toBe(true)
})

test('course pages with a campus or a contact path inside them are kept', () => {
  for (const u of [
    'https://sit.ac.nz/programme/course/New%20Zealand%20Certificate%20in%20Cookery%20(Level%204)/campus/Queenstown',
    'https://www.sit.ac.nz/Programme/campus/Invercargill/course/Bachelor_of_Hotel_Management',
    'https://www.trinity.sa.edu.au/contact/enrolments/international-students',
    'https://www.academyofdiving.ac.nz/p-course-cert.php',
    'https://www.academyofdiving.ac.nz/course.php',
    'https://www.example.edu.au/courses/bachelor-of-relocation-studies',
    'https://www.example.ac.nz/study/allocation-of-places',
  ]) expect(refused(u), u).toBe(false)
})

test('only unproven bindings change: never a page read with an identity, set by hand, locked or an active official link', () => {
  expect(mig).toMatch(/coalesce\(cp\.basis, ''\) <> 'manual'\s+and not \(cp\.read_status = 'read' and cp\.identity_basis is not null\)/)
  expect(mig).toContain("k.field in ('official_url', 'course_url')")
  expect(mig).toMatch(/a page to be refused is an active official link/)
  expect(mig).toContain("set status = 'mismatch', read_status = 'not_course_page', identity_basis = null, next_read_at = null")
  expect(mig).toMatch(/on conflict \(course_id, url\) do nothing/)
  expect(mig).toMatch(/guard: active cron jobs changed/)
  expect(mig).toMatch(/guard: manual locks changed/)
  expect(mig).toMatch(/guard: consumer API changed/)
})
