// Engine-V74-ReaderNormalisation fixtures. SYNTHETIC pages: invented text in the shapes recorded in the admin evidence (S2-Reader stale year; S1-Build
// p0-curtin collision record; CSU 029254F record). No stored page is copied. Every pattern here stands for configuration, never for engine code.
export const YEAR = 2027
export const page = (body, h1 = 'Synthetic Course') => `<html><body><h1>${h1}</h1><p>International students</p>${body}</body></html>`
const DMY = '(?<day>\\d{1,2})\\s+(?<month>[A-Z][a-z]+)\\s+(?<year>{year})'
const MDY = '(?<month>[A-Z][a-z]+)\\s+(?<day>\\d{1,2}),\\s+(?<year>{year})'
export const FEE = (yr) => `International[^\\n]{0,80}?${yr}[^\\n]{0,40}?A?\\$\\s?([0-9][0-9,]+)`
export const view = { page_view: { marker: 'International' } }
export const DATED = { ...view, patterns: { intakes: [{ kind: 'dated', re: DMY }] } }
export const DATED_MDY = { ...view, patterns: { intakes: [{ kind: 'dated', re: MDY }] } }
export const RULES = {
  audience_patterns: ['international=international', 'domestic=domestic|commonwealth supported'],
  date_role_patterns: ['commencement=(?:classes|teaching|course)?[ ]?(?:starts?|commences?|start dates?)', 'application=applications?(?: (?:open|close|due))?', 'event=(?:upcoming )?events?|register now'],
  fee_role_patterns: ['tuition=international|tuition', 'domestic=domestic|commonwealth supported', 'deposit=deposits?'],
  currency_patterns: ['AUD=A[$]|AUD', 'NZD=NZ[$]|NZD'],
}
export const CTX = { provider_id: 'p-1', course_id: 'c-1', evidence_id: 'e-1', source_sha256: 'a'.repeat(64), evidence_role: 'course_page', mapping_id: 'm-1', mapping_version: 7, mapping_digest: 'd-1', reader_build: 'b-1', target_year: YEAR }
export const PAGES = {
  // the Trimester 1, 2028 application window printed beside a 2027 date that is also a real Trimester 3 start
  applicationWindow: page('<table><tr><th>Study period</th><th>Applications open</th><th>Applications close</th></tr><tr><td>Trimester 1, 2028</td><td>30 August 2027</td><td>16 December 2027</td></tr></table>'),
  // the start column last: a nearest-label rule alone would give both dates the start role
  mixedHeader: page('<table><tr><th>Study period</th><th>Applications close</th><th>Start date</th></tr><tr><td>Trimester 3</td><td>16 July 2027</td><td>30 August 2027</td></tr></table>'),
  // only one header word is a configured role, and the census date stands under another column
  census: page('<table><tr><th>Period</th><th>Start date</th><th>Census date</th></tr><tr><td>Semester 1</td><td>1 March 2027</td><td>31 March 2027</td></tr></table>'),
  event: page('<h2>Upcoming events</h2><p>21 January 2027</p><p>Discovery Day</p>'),
  offshore: page('<h2>Start dates</h2><ul><li>Session 1 : March 1, 2027 On Campus Riverside</li><li>Term 3 : August 30, 2027 On Campus Partner Institute</li></ul>'),
  impossible: page('<p>Classes start 31 February 2027</p><p>Classes start 1 March 2027</p>'),
  impossibleSamePeriod: page('<p>Semester 1 starts 30 February 2027</p><p>Semester 1 starts 1 March 2027</p>'),
  mixed: page('<p>International 2027 fee A$42,000 per year</p><p>Classes start 31 April 2027</p><p>Classes start 5 July 2027</p><h2>Upcoming events</h2><p>21 January 2027</p>'),
}
