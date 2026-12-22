// Untether-Core C1 term-date join: the comparison with today's reader, security.course_section_term_proof_v1 (a pure IMMUTABLE database function).
// term_date_join/baseline.json holds its answers for the corpus picked here (every third generated page and S3-Build's two fixtures), read on
// 20 Dec 2026 by one read-only SELECT (no write, no capture, no spend) with md5 checks of every input as the database received it.
import crypto from 'node:crypto'
import { generate, S3_TERM, DATE_FORMATS, ENGLISH } from './term-corpus.mjs'

export const BASELINE_FUNCTION = { name: 'security.course_section_term_proof_v1', md5: '91b79f74e9053218e6b4cb938ea894eb', read: '2026-12-20' }
export function pickedCases() {
  const all = [...Object.entries(S3_TERM).map(([id, f]) => ({ id: 's3-' + id, layout: f.layout, formats: DATE_FORMATS, input: f.input, text: f.text })), ...generate()]
  return all.slice(0, 2).concat(all.slice(2).filter((_, i) => i % 3 === 0))
}
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex')
const BASE = ['open=Example section for international applicants', 'close=Course code', 'identity=Registry code', 'table=Start dates', 'stop=Language requirements',
  'deny=not available', 'separator= — ', 'non_target=T9', 'term=T1', 'term=T2', 'term=T3', 'term=T9']
/** The inputs the database received, as the baseline recorded them: the page text, the layout lines beyond the shared ones, and the rest. */
export function inputDigest(c) {
  const ex = c.layout.filter((x) => !BASE.includes(x))
  return { h: md5(c.text), x: md5('[' + ex.map((v) => JSON.stringify(v)).join(', ') + ']'),
    p: `${c.formats.length === DATE_FORMATS.length ? '0' : c.formats[c.formats.length - 1]}|${c.input.code}|${c.input.terms.join(',')}|${c.input.start ?? ''}` }
}
/** The operation's answer in the database function's own shape. */
export function opProof(term, c) {
  const keys = { ...ENGLISH }
  const layout = { ...term.readerLayout(c.layout), date_formats: c.formats }
  return term.termProof(c.text, layout, c.input.code, c.input.terms, c.input.start, term.names(keys))
}
