// Guards: CF-247 s1808 (COORD-20261208-426 item 4a, COORD-20261208-428; Platform Admin 8 Dec 2026 09:24): the calendar reader reads 2027 calendars that print the date first ("1 March 2027 ... SESSION 1 Begins", CSU) or the year once before several periods ("2027 Start Dates Term 1 - 8 March ...", CQU), never a range, orientation, census or proposed line; the page's schema.org CourseInstance entries (never a domestic-only one) follow page-text-v1's text as a marked section and fields-v1 reads them only when a mapping asks; no day is ever inferred from a month
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { test, expect } from '@playwright/test'

const run = (name, body) => {
  const dir = fs.mkdtempSync(`/tmp/${name}-`)
  fs.writeFileSync(`${dir}/t.ts`, `import { readCalendar, CALENDAR_V1 } from "${process.cwd()}/supabase/functions/coverage-sweep/ondemand-calendar.ts";
import { courseInstanceLines, readFields, JSON_LD_HEAD } from "${process.cwd()}/supabase/functions/coverage-sweep/ondemand.ts";
import { readPageText } from "${process.cwd()}/supabase/functions/coverage-sweep/page-text.ts";
${body}`)
  execFileSync('node_modules/.bin/esbuild', [`${dir}/t.ts`, '--bundle', '--platform=node', '--format=esm', `--outfile=${dir}/t.mjs`, '--log-level=error'])
  return JSON.parse(execFileSync('node', [`${dir}/t.mjs`]).toString())
}

test('calendar-v1.2.0: CQU and CSU 2027 calendars read to the dates the Platform Admin approved; proposed, orientation and other years are not', () => {
  const got = run('s1808a', `const cqu = "2027 Start Dates English for Academic Purposes: 22 February, 12 April\\n2027 Start Dates Term 1 - 8 March Term 2 - 12 July Term 3 - 8 November\\n2028 Start Dates (Proposed) Term 1 - 6 March Term 2 - 10 July";
const csu = "22 February 2027 - 26 February 2027 2027 Session 1 On Campus Orientation On Campus Orientation begins for Session 1.\\n1 March 2027 2027 SESSION 1 Begins Session 1 2027 Online study and on campus classes commence\\n12 July 2027 2027 SESSION 2 Begins Session code: 202760\\n15 November 2027 2027 SESSION 3 Begins Session code: 202790\\n8 January 2027 2026 Session 3 Final date for Late Withdrawal";
const rows = (t: string, y: number) => readCalendar(t, y).map((r) => [r.period, r.date]);
console.log(JSON.stringify({ v: CALENDAR_V1, cqu: rows(cqu, 2027), cqu28: rows(cqu, 2028), csu: rows(csu, 2027), quote: readCalendar(cqu, 2027)[1].quote,
  old: rows("Semester 1 | 22 February 2027\\nTrimester 2 commences Monday 11 May 2027", 2027) }));`)
  expect(got.v).toBe('calendar-v1.2.0')
  expect(got.cqu).toEqual([['Term 1', '2027-03-08'], ['Term 2', '2027-07-12'], ['Term 3', '2027-11-08']])
  expect(got.cqu28).toEqual([])
  expect(got.csu).toEqual([['Session 1', '2027-03-01'], ['Session 2', '2027-07-12'], ['Session 3', '2027-11-15']])
  expect(got.quote).toBe('2027 Start Dates Term 1 - 8 March Term 2 - 12 July Term 3 - 8 November')
  expect(got.old).toEqual([['Semester 1', '2027-02-22'], ['Trimester 2', '2027-05-11']])
})

test('JSON-LD: CourseInstance lines in the page text, a domestic-only one never, untrusted characters removed; fields-v1 reads them only on request', () => {
  const got = run('s1808b', `const ld = { "@type": "Course", name: "Bachelor of Nursing", hasCourseInstance: [
  { "@type": "CourseInstance", name: "BN - Term 1, 2027 - onsite - Rockhampton - Full-time", startDate: "2027-03-08", audience: { audienceType: "DOMESTIC" } },
  { "@type": "CourseInstance", name: "BN - Term 1, 2027 - onsite - Rockhampton - Full-time", startDate: "2027-03-08", audience: { audienceType: "INTERNATIONAL" } },
  { "@type": "CourseInstance", name: "BN <b>Term 2</b>, 2027", startDate: "2027-07-12" } ] };
const html = "<html><head><script type=\\"application/ld+json\\">" + JSON.stringify(ld) + "</script></head><body><h1>BN</h1><p>Text</p></body></html>";
const m: any = { json_ld: { course_instances: true }, patterns: { intakes: [{ kind: "dated", re: "schema\\\\.org CourseInstance \\\\| course: [^|]+\\\\| name: [^|]*?(?<period>Term \\\\d), {year}[^|]*\\\\| startDate: (?<year>{year})-(?<month>\\\\d{2})-(?<day>\\\\d{2}) \\\\| audience: INTERNATIONAL" }] } };
const t = readPageText(html, "https://x.edu.au/c");
const body = t.text.split("\\n" + JSON_LD_HEAD)[0];
console.log(JSON.stringify({ lines: courseInstanceLines(html), tail: t.text.endsWith(courseInstanceLines(html).join("\\n")), json_ld: t.json_ld,
  on: readFields(body, m, 2027, null, html).intakes.map((x: any) => [x.period, x.date, x.kind]), off: readFields(body, { ...m, json_ld: undefined }, 2027, null, html).intakes.length,
  none: courseInstanceLines("<html><body>no data</body></html>").length }));`)
  expect(got.lines).toHaveLength(2)
  expect(got.lines.join('\n')).not.toContain('DOMESTIC')
  expect(got.lines[1]).toContain('name: BN  b Term 2 /b , 2027'.replace(/\s+/g, ' '))
  expect(got.lines.join('\n')).not.toMatch(/[<>]/)
  expect(got.tail).toBe(true)
  expect(got.json_ld).toBe('schema-org-course-instance-v1')
  expect(got.on).toEqual([['Term 1', '2027-03-08', 'dated']])
  expect(got.off).toBe(0)
  expect(got.none).toBe(0)
})
