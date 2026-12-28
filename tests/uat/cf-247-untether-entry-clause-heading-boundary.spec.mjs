// Guards: CF-247 s2226 B6 AdmitNow-Field-AcademicEntry, release 354 §1 and GOLD2. A matched plain heading's entry clause and evidence span must stop inside the containing element when HTML omits optional end tags.
import { test, expect } from '@playwright/test'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

let accordion
test.beforeAll(async () => { accordion = (await loadOps()).accordion })

const paragraphs = [
  ['paragraph', '<p>Certificate required.</p>', '<p>Certificate required.', 'Certificate required.'],
  ['list', '<ul><li>Certificate required.</li><li>Diploma accepted.</li></ul>',
    '<ul><li>Certificate required.<li>Diploma accepted.</ul>', 'Certificate required. Diploma accepted.'],
]

for (const [kind, heading] of [['h2', '<h2>Entry</h2>'], ['bold', '<p><strong>Entry</strong></p>']]) {
  for (const [label, explicit, implicit, expected] of paragraphs) {
    test(kind + ' entry section excludes the footer with explicit and optional ' + label + ' endings', () => {
      const rules = { field: 'aer', keys: {
        'all.section_plain_headings': [kind],
        'all.section_heading_patterns': ['^Entry$'],
      } }
      for (const body of [explicit, implicit]) {
        const html = '<main>' + heading + body + '</main><footer>Other course only.</footer>'
        const answer = accordion.answer({ rules, evidence: { content_type: 'text/html' } }, new TextEncoder().encode(html))
        expect(answer.ok, body).toBe(true)
        expect(answer.result.complete, body).toBe(true)
        expect(answer.result.sections, body).toHaveLength(1)
        const [section] = answer.result.sections
        expect(answer.result.matched, body).toEqual([section.id])
        expect(section.body_text, body).toBe(expected)
        const span = answer.spans.find(s => s.id === section.body_span)
        expect(span, body).toBeDefined()
        expect(span.text, body).toBe(expected)
        expect(span.end, body).toBeLessThanOrEqual(html.indexOf('</main>'))
        expect(html.slice(span.start, span.end).replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim()).toBe(expected)
      }
    })
  }
}
