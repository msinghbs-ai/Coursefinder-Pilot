// Untether-Core C1 table: the comparison corpus and fixtures. Synthetic tables only: every heading, label, value and date is invented for the test.
// S3-Build's QA-1 fixtures (reordered-columns, two-equal-tables), the term-block page shape release 60 names for an offshore/onshore key-dates page,
// and a seeded generator of HTML tables (merged cells, header cells, empty rows, unclosed cells, markup inside cells) and Markdown tables.

export const S3_TABLE = {
  'reordered-columns': { expected: [['A', 12], ['B', 24]], roles: { '^Name$': 'label', '^Value$': 'value' }, required: ['label', 'value'],
    html: '<html><body><h2>Example values</h2><table><tr><th>Value</th><th>Name</th></tr><tr><td>12</td><td>A</td></tr><tr><td>24</td><td>B</td></tr></table></body></html>' },
  'two-equal-tables': { expected: [], hold: 'AMBIGUOUS', roles: { '^Name$': 'label', '^Value$': 'value' }, required: ['label', 'value'],
    html: '<html><body><table><tr><th>Name</th><th>Value</th></tr><tr><td>A</td><td>12</td></tr></table>' +
      '<table><tr><th>Value</th><th>Name</th></tr><tr><td>24</td><td>B</td></tr></table></body></html>' },
}

// release 60: a key-dates page in term blocks; each block's table prints an offshore and an onshore column. Only the configured role map says which
// column is the international application deadline; nothing in code knows the words.
export const TERM_BLOCKS_MD = [
  '# Example key dates',
  '',
  '- Term A 2027 application and offer key dates',
  '',
  '| Key dates | Offshore | Onshore |',
  '| --- | --- | --- |',
  '| Application closing date | Sunday, 15 November 2026 | Thursday, 14 January 2027 |',
  '| Term start | Monday, 15 February 2027 | Monday, 15 February 2027 |',
  '',
  '- **Term B 2027 application and offer key dates**',
  '',
  '| Key dates | Offshore | Onshore |',
  '| --- | --- | --- |',
  '| Application closing date | Thursday, 25 February 2027 | Thursday, 29 April 2027 |',
  '| Term start | Monday, 31 May 2027 | Monday, 31 May 2027 |',
  '',
  '- **Term C 2027 application and offer key dates**',
  '',
  '| Key dates | Offshore | Onshore |',
  '| --- | --- | --- |',
  '| Application closing date | Thursday, 10 June 2027 | Thursday, 12 August 2027 |',
  '| Term start | Monday, 13 September 2027 | Monday, 13 September 2027 |',
].join('\n')
export const OFFSHORE_ROLES = { '^Key dates$': 'label', '^Offshore$': 'deadline' }

function prng(seed) { let s = seed >>> 0; return () => { s = (s * 1664525 + 1013904223) >>> 0; return s / 2 ** 32 } }
const pick = (r, a) => a[Math.floor(r() * a.length)]
/** n seeded HTML tables in the forms today's htmlTableGrid reads. */
export function generateHtml(n = 300, seed = 20261222) {
  const r = prng(seed), out = []
  const word = () => pick(r, ['Alpha', 'Beta value', 'Gamma 12', '<b>Delta</b>', 'Epsilon &amp; Zeta', '7.5', '$12,000', '', '  ', 'Eta<br>Theta', '&nbsp;', 'Iota &#8211; Kappa'])
  for (let k = 0; k < n; k++) {
    const rows = 1 + Math.floor(r() * 6), cols = 1 + Math.floor(r() * 5)
    let html = `<h3>Example table ${k}</h3><table${r() < 0.2 ? ' class="x"' : ''}>` + (r() < 0.3 ? '<thead>' : '')
    for (let i = 0; i < rows; i++) {
      html += `<tr${r() < 0.05 ? ' style="display:none"' : ''}>`
      for (let j = 0; j < cols; j++) {
        if (r() < 0.08) continue
        const tag = i === 0 && r() < 0.7 ? 'th' : 'td'
        const rs = r() < 0.1 ? ` rowspan="${2 + Math.floor(r() * 2)}"` : '', cs = r() < 0.1 ? ` colspan=${2 + Math.floor(r() * 2)}` : ''
        const hid = r() < 0.04 ? ' hidden' : ''
        html += `<${tag}${rs}${cs}${hid}>${word()}` + (r() < 0.9 ? `</${tag}>` : '')
      }
      html += r() < 0.9 ? '</tr>' : ''
      if (i === 0 && html.includes('<thead>')) html += '</thead><tbody>'
    }
    html += (html.includes('<tbody>') ? '</tbody>' : '') + '</table>'
    out.push({ id: `html-${k}`, html })
  }
  return out
}
