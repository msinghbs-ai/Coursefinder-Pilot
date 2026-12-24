// T06: a page printing two genuine starts, an application closing date and an event date, read by main's own reader (coverage-sweep), as the text the
// case t06.sql loads. Synthetic: every word and date is made here, two years ahead as in seed.sql.
import crypto from 'node:crypto'
import { pathToFileURL } from 'node:url'
import { page, view, RULES } from '../reader-typed-candidates/cases.mjs'

const load = (f) => import(pathToFileURL(`supabase/functions/coverage-sweep/${f}`).href)
const id = (k) => crypto.createHash('md5').update(`fx:${k}`).digest('hex').replace(/(.{8})(.{4})(.{4})(.{4})(.{12})/, '$1-$2-$3-$4-$5')  // as fx.id

export async function reading() {
  const od = await load('ondemand.ts'), tc = await load('typed-candidates.ts')
  const year = new Date().getUTCFullYear() + 2
  const mapping = { ...view, patterns: { intakes: [{ kind: 'dated', re: '(?<day>\\d{1,2})\\s+(?<month>[A-Z][a-z]+)\\s+(?<year>{year})' }] } }
  const raw = page(`<h2>International</h2><p>Classes start 1 March ${year}</p><p>Classes start 5 July ${year}</p>`
    + `<h2>Applications close</h2><p>21 January ${year}</p><h2>Upcoming events</h2><p>28 January ${year}</p>`)
  const text = od.prepareText(raw), output = od.readFields(text, mapping, year, null, raw)
  const typed = tc.typedCandidates(output, mapping, { provider_id: id('p1'), course_id: id('c1'), evidence_id: id('pg-c1'), source_sha256: 'set by the case', evidence_role: 'page', mapping_id: id('p1'),
    mapping_version: 1, mapping_digest: 'set by the case', reader_build: 'aaaaaaaaaaaa', target_year: year, url: 'https://p1.example.test/courses/c1' }, { ...RULES, note_patterns: ['none=fixture note'] }, { text, raw })
  const sql = `create table fx.reading as select $reading$${JSON.stringify({ text, mapping, output, typed })}$reading$::jsonb r;`
  return { year, typed: typed.map((r) => [r.value.date, r.disposition, ...r.holds]), sql }
}
