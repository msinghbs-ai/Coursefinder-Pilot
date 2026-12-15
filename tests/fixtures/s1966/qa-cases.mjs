// CF-247 s1966: S3-Release-QA's attack on the typed reader (Admin #3036 D and M5 cases, #3079 V4 cases, #3107 N cases) with close variants. SYNTHETIC pages: invented words and amounts; no stored page is
// copied. Every list here stands for configuration. T: [name, records, right]: right = both values must be direct proof; otherwise none may be.
import * as od from '../../../supabase/functions/coverage-sweep/ondemand.ts'
import * as tc from '../../../supabase/functions/coverage-sweep/typed-candidates.ts'
export const Y = 2027
export const R = { audience_patterns: ['international=international (?:students?|applicants?|fee-paying(?: students?)?)', 'domestic=domestic|australian (?:citizens?|students?|residents?)|local students?'], fee_role_patterns: ['tuition=tuition fee|estimated annual fee', 'total=total', 'neutral=annual'], period_patterns: ['annual=annual|per year', 'total=total'], date_role_patterns: ['commencement=classes start', 'event=open day'], currency_patterns: ['AUD=\\yAUD|\\yA[$]'] }
export const M = { page_view: { marker: 'International' }, fee: { period: 'annual' }, patterns: { fee: '(?:Tuition|Estimated annual) fee(?: {year})?:? (?:(?:AUD|USD|CAD) [$]|A[$]|AUD )([0-9,]+)', intakes: [{ kind: 'dated', re: '(?<day>\\d{1,2})\\s+(?<month>[A-Z][a-z]+)\\s+(?<year>{year})' }] }, year_context: [{ source: 'text', re: 'Fees {year}' }] }
export const CONTEXT = { provider_id: 'p', evidence_id: 'e', source_sha256: 'a'.repeat(64), evidence_role: 'course_page', mapping_id: 'm', mapping_version: 1, mapping_digest: 'd', reader_build: 'b', target_year: Y }
export const read = (b, m = M) => { const h = `<html><body><h1>Synthetic Course</h1>${b}</body></html>`, t = od.prepareText(h), f = { ...od.readFields(t, m, Y, 'https://u.invalid/c', h), international_view: true }; return tc.typedCandidates(f, m, CONTEXT, R, { text: t, raw: h }) }
export const F = `<p>Tuition fee ${Y}: A$9,000 per year</p>`, S = `<p>Classes start 1 March ${Y}</p>`, I = '<h2>International students</h2>'
export const T = []
const add = (n, b, right = false, m) => T.push([n, read(b, m), right])
add('D0 right: plain good page', I + F + S, true)
for (const w of ['Unavailable to international students', 'International students are ineligible', 'International students are excluded', 'International students are prohibited from enrolling', 'Not available to international students', 'Closed to international students', 'International students (suspended)', 'Former international students', 'International students*', 'International students?']) add(`heading "${w}"`, `<h2>${w}</h2>${F}${S}`)
for (const w of ['These figures apply to local residents only', 'These figures apply to local residents only.', 'Offshore delivery', 'The following is for people already living here.', 'In 2025 the rules below applied to others.', 'Superseded', 'Example only:']) add(`between heading and value "${w}"`, `${I}<p>${w}</p>${F}${S}`)
for (const w of ['(example only)', '(superseded)', '(cancelled)', '(to be confirmed)', '*', '†', 'deferred', 'for the previous intake']) add(`after the value "${w}"`, `${I}<p>Tuition fee ${Y}: A$9,000 per year ${w}</p><p>Classes start 1 March ${Y} ${w}</p>`)
for (const w of ['(example only)', '* example only', 'for local residents only']) add(`on the next line "${w}"`, `${I}<p>Tuition fee ${Y}: A$9,000 per year<br>${w}</p><p>Classes start 1 March ${Y}<br>${w}</p>`)
for (const [n, l] of [['USD with an AUD mention after', 'USD $43,300 (AUD equivalent shown separately)'], ['USD, AUD elsewhere on the line', 'USD $43,300, not AUD'], ['CAD, AUD in brackets', 'CAD $43,300 (AUD)']]) add(`M5 currency: ${n}`, `${I}<p>Fees ${Y}</p><p>Estimated annual fee ${l}</p>`)
for (const w of ['The following figures apply only to local residents.', 'Example figures are not applicable to this course.', 'Not available in 2027', 'Only students taking a different course qualify.']) add(`V4 between "${w}"`, `${I}<p>${w}</p>${F}${S}`)
for (const w of ['These values were superseded.', 'For the preceding course only.']) { add(`V4 after "${w}"`, `${I}${F}${S}<p>${w}</p>`); add(`V4 after, in a list, "${w}"`, `${I}${F}${S}<ul><li>${w}</li></ul>`); add(`right: the same words under the next heading "${w}"`, `${I}${F}${S}<h2>Other</h2><p>${w}</p>`, true) }
for (const a of ['hidden', 'aria-hidden="true"', 'style="display:none"']) { add(`V4 heading with ${a}`, `<h2 ${a}>International students</h2>${F}${S}`); add(`V4 parent with ${a}`, `<div ${a}>${I}</div>${F}${S}`); add(`V4 value with ${a}`, `${I}<div ${a}>${F}${S}</div>`) }
// S3-Release-QA #3107 (N1 to N8) on Pilot #2271 fe32a5e48, and close variants
const TH = (h) => `<table><tr><th ${h}>International students Tuition fee per year</th><th ${h}>International students Classes start</th></tr><tr><td>A$9,000</td><td>1 March ${Y}</td></tr></table>`
for (const h of ['hidden', 'style=display:none', 'aria-hidden=true']) add(`N1 table headers with ${h}`, TH(h))
add('N1 one hidden column beside them', `${I}<table><tr><th>Tuition fee ${Y} per year</th><th hidden>Classes start</th></tr><tr><td>A$9,000</td><td>1 March ${Y}</td></tr></table>`)
for (const st of ['display:none', 'visibility:hidden', 'color:red;display:none']) { add(`N2 heading with an unquoted style ${st}`, `<h2 style=${st}>International students</h2>${F}${S}`); add(`N3 all inside an unquoted style ${st}`, `<div style=${st}>${I}${F}${S}</div>`) }
for (const h of ['<h3>These values were superseded.</h3>', '<h3>Exceptions</h3><p>Only students taking a different course qualify.</p>', '<h4>Note</h4>', '<dl><dt>Note</dt><dd>Superseded</dd></dl>']) add(`N4 N5 under a lower heading ${h}`, `${I}${F}${S}${h}`)
for (const e of ['section', 'article', 'form']) { add(`N6 right after a closed ${e}`, `<${e}>${I}${F}${S}</${e}><p>These values were superseded.</p>`); add(`N7 right after the ${e} inside`, `${I}<${e}>${F}${S}</${e}><p>These values were superseded.</p>`) }
add('N8 another year beside a fee that prints none', `${I}<p>Fees 2026</p><p>Tuition fee: A$9,000 per year</p>`, false, { ...M, year_context: [{ source: 'text', re: '{year}' }], patterns: { fee: 'Tuition fee: A[$]([0-9,]+)' }, fee: { period: 'annual' } })
add('right: a heading of the same level ends the block', `${I}${F}${S}<h2>Exceptions</h2><p>These values were superseded.</p>`, true)
add('right: the page footer ends the block', `${I}${F}${S}<footer><p>Privacy and terms</p></footer>`, true)
add('V4 heading in a comment', `<!-- ${I} -->${F}${S}`)
for (const b of ['total', 'garbage', '']) add(`V4 fee basis "${b}" under a yearly label`, `${I}${F}`, false, { ...M, fee: { period: b } })
add('V4-12 right: a domestic start beside them', `${I}${F}${S}<h2>Domestic students</h2><p>Classes start 5 July ${Y}</p>`, true)
const camp = (keep, skip) => ({ ...M, intake_locations: { keep, skip } }); add('D12 one campus both kept and skipped', `${I}${F}<p>Classes start 1 March ${Y} North</p>`, false, camp(['North'], ['North']))
