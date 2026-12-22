// Untether-Core C1 fee-schedule block: the comparison corpus. Synthetic documents only: every code, title, amount and wording is invented for the
// test (no catalogue value). Families: S3-Build's QA-1 C1 fixture drafts (shared-header, conflicting-A), then a seeded generator over the layouts
// today's parser reads (PDF row streams, Markdown and HTML captures; headings, audience lines, captions, multi-code and mixed cells, ranges, duplicate
// codes, out-of-range amounts, listed codes, amount headers and the split-block list).

/** S3-Build QA-1 fee fixtures: A and B share one semester price under one heading; a conflicting A row rejects A entirely, B keeps 13,000. */
export const S3_FEE = {
  'shared-header': {
    names: { A: '990001A', B: '990002B' },
    expected: [['A', 13000, 'semester', 2027], ['B', 13000, 'semester', 2027]],
    doc: { type: 'application/pdf', schedule: { fee_year: 2027, fee_period: 'semester', codes: ['990001A', '990002B'] },
      rows: ['Fee schedule', '2027 International tuition fees per semester', 'Course | CRICOS | Fee', 'Bachelor of Example Studies | 990001A | $13,000',
        'Bachelor of Sample Arts | 990002B | $13,000', 'Table 2 Domestic contributions'] },
  },
  'conflicting-A': {
    names: { A: '990001A', B: '990002B' },
    expected: [['B', 13000, 'semester', 2027]],
    doc: { type: 'application/pdf', schedule: { fee_year: 2027, fee_period: 'semester' },
      rows: ['Fee schedule', '2027 International tuition fees per semester', 'Course | CRICOS | Fee', 'Bachelor of Example Studies | 990001A | $13,000',
        'Bachelor of Sample Arts | 990002B | $13,000', 'Bachelor of Example Studies (second campus) | 990001A | $14,500'] },
  },
}

function prng(seed) { let s = seed >>> 0; return () => { s = (s * 1664525 + 1013904223) >>> 0; return s / 2 ** 32 } }
const pick = (r, a) => a[Math.floor(r() * a.length)]

/** n seeded documents, each with its own registration and key overrides (audience and split-block rules as a university would configure them). */
export function generate(n = 400, seed = 20261220) {
  const r = prng(seed), docs = []
  const code = (i, lower = false, seven = false) => (seven ? String(9900000 + i) : `99${String(1000 + i).slice(-4)}${lower ? 'x' : pick(r, ['A', 'B', 'C', 'K', 'M', '1', '7'])}`)
  const money = (v) => pick(r, [`$${v.toLocaleString('en-AU')}`, `AUD $${v.toLocaleString('en-AU')}`, `$${v}`, `A$ ${v.toLocaleString('en-AU')}`, `$${v.toLocaleString('en-AU')}.00`, `$${v.toLocaleString('en-AU')}/year`])
  for (let d = 0; d < n; d++) {
    const year = pick(r, [2026, 2027, 2028]), period = pick(r, ['year', 'year', 'semester', 'trimester', 'session', 'term'])
    const unitWords = { year: ['annual', 'per year', 'per annum', 'per EFTSL', 'full-time year'], semester: ['per semester'], trimester: ['per trimester'], session: ['per session'], term: ['per term'] }
    const headYear = r() < 0.85 ? year : year + 1
    const headPeriod = r() < 0.85 ? pick(r, unitWords[period]) : pick(r, unitWords[pick(r, ['year', 'semester'])])
    const audience = r() < 0.7 ? 'International ' : ''
    const headings = [`${headYear} ${audience}${pick(r, ['tuition fees', 'Tuition Fees', 'fees', 'course fees'])} ${headPeriod}`]
    if (r() < 0.2) headings.push(pick(r, ['(indicative)', 'Commencing students']))
    const pre = []
    if (r() < 0.5) pre.push(pick(r, ['Fee schedule', 'Schedule of fees', 'Course fee list']))
    if (r() < 0.45) pre.push(pick(r, ['Overseas students', 'For international students', `Overseas students ${pick(r, [year, year, year - 1])}`]))
    if (r() < 0.15) pre.push(pick(r, ['Domestic students', `${year - 1} fees`]))
    const rows = [...pre, ...headings]
    if (r() < 0.6) rows.push(pick(r, ['Course | CRICOS | Fee', 'Program | Code | Annual fee (AUD)', 'Course name | CRICOS code | Tuition fee']))
    const codes = []
    const nRows = 2 + Math.floor(r() * 7)
    for (let i = 0; i < nRows; i++) {
      const c = code(d * 20 + i, r() < 0.04, r() < 0.04), amount = pick(r, [12500, 13000, 28000, 31632, 41000, 47500, 9000, 160000])
      codes.push(c)
      const title = pick(r, ['Bachelor of Example Studies', 'Master of Sample Science', 'Diploma of Testing', 'General English (example)', 'Graduate Certificate of Trial Work'])
      const kind = r()
      if (kind < 0.07) { const c2 = code(d * 20 + i + 10); codes.push(c2); rows.push(`${title} | ${c}, ${c2} | ${money(amount)}`) }
      else if (kind < 0.1) rows.push(`${title} | ${c} and ${code(d * 20 + i + 11)} | ${money(amount)}`)
      else if (kind < 0.14) rows.push(`${title} | ${c} | ${money(amount)} - ${money(amount + 4000)}`)
      else if (kind < 0.17) rows.push(`${c} | ${title} | ${money(amount)} | ${code(d * 20 + i + 12)} | ${title} 2 | ${money(amount + 1000)}`)
      else rows.push(`${title} | ${c} | ${money(amount)}`)
      if (r() < 0.06) rows.push(`${title} (part time) | ${c} | ${money(pick(r, [amount, amount + 2500]))}`)
      if (r() < 0.04) rows.push(`${title} | ${c} | ${money(amount)} | Domestic students`)
    }
    if (r() < 0.35) rows.push(pick(r, ['Table 3 Other charges', `${year} Domestic fees per year`, 'Notes: fees are indicative', `${year} International tuition fees ${headPeriod}`]))
    if (r() < 0.25) rows.push(`Bachelor of Later Table | ${code(d * 20 + 19)} | ${money(30000)}`)
    const listed = r() < 0.45 ? codes.filter(() => r() < 0.6) : null
    const amountHeader = r() < 0.15 ? pick(r, ['Annual fee (AUD)', 'Tuition fee', 'Missing header']) : null
    const keys = {}
    if (r() < 0.5) keys['fees.schedule_document_audience_patterns'] = ['overseas students|international students']
    if (r() < 0.5) keys['fees.schedule_other_audience_patterns'] = ['\\bdomestic\\b']
    if (r() < 0.2) keys['fees.period_patterns'] = ['first_year=first[[:space:]]+year']
    const schedule = { fee_year: year, fee_period: period, ...(listed && listed.length ? { codes: listed } : {}), ...(amountHeader ? { amount_header: amountHeader } : {}) }
    const form = r()
    if (form < 0.7) docs.push({ id: `gen-${d}-pdf`, keys, doc: { type: 'application/pdf', schedule, rows } })
    else if (form < 0.85) docs.push({ id: `gen-${d}-md`, keys, doc: { type: 'text/markdown', schedule, text: rows.map((x) => (x.includes(' | ') ? `| ${x.split(' | ').join(' | ')} |` : x)).join('\n') } })
    else {
      const tableRows = rows.filter((x) => x.includes(' | '))
      const head = pick(r, ['Course | CRICOS | Fee', 'Program | Code | Annual fee (AUD)'])
      const bare = r() < 0.3
      const cell = (c) => (bare ? c.replace(/^\$(\d{1,3}(?:,\d{3})+)$/, '$1') : c.replace(/^(\$\d{1,3}(?:,\d{3})+)$/, (m) => (r() < 0.2 ? m + '*' : m)))
      const html = `<html><body>${rows.filter((x) => !x.includes(' | ')).map((x) => `<p>${x}</p>`).join('')}<table><tr>${head.split(' | ').map((h) => `<th>${h}</th>`).join('')}</tr>` +
        tableRows.map((x) => `<tr>${x.split(' | ').map((c) => `<td>${cell(c)}</td>`).join('')}</tr>`).join('') + `</table></body></html>`
      docs.push({ id: `gen-${d}-html`, keys, doc: { type: 'text/html', schedule: { ...schedule, header: pick(r, ['CRICOS|Code', 'Fee', 'Nothing matches this']), ...(bare ? { bare_amounts: true } : {}) }, text: html } })
    }
  }
  // the split-block list (configured): year and audience once for the document, one fee line per code-opened block
  for (let d = 0; d < 40; d++) {
    const year = pick(r, [2026, 2027]), rows = [`Course fees ${pick(r, [year, year, year + 1])}`, pick(r, ['For international students', 'Fees list'])]
    for (let i = 0; i < 4; i++) {
      const c = code(5000 + d * 10 + i)
      rows.push(`${c} Example course ${i}`)
      if (r() < 0.15) rows.push('Course heading: Another example')
      const k = r()
      if (k < 0.75) rows.push(`Tuition fee ${year}: $${pick(r, [24000, 31500, 9000])}`)
      else if (k < 0.85) rows.push(`Tuition fee ${year + 1}: $${pick(r, [24000, 31500])}`)
      else if (k < 0.92) { rows.push(`Tuition fee ${year}: $24,000`); rows.push(`Tuition fee ${year}: $25,000`) }
      if (r() < 0.1) rows.push(`${c} repeated`)
    }
    docs.push({ id: `split-${d}`, keys: { 'fees.schedule_document_audience_patterns': ['international students'], 'fees.schedule_block_year_patterns': ['course fees {year}'],
      'fees.schedule_block_fee_patterns': ['tuition fee {year}:'], 'fees.schedule_block_heading_patterns': ['^course heading:'], 'fees.schedule_block_end_patterns': ['^end of list'] },
      doc: { type: 'application/pdf', schedule: { fee_year: year, fee_period: 'year' }, rows } })
  }
  return docs
}
