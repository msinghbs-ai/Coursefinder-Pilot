// Untether-Core C1 term-date join: the comparison corpus. Synthetic pages only: every code, term, heading and date is invented for the test.
// Families: S3-Build's QA-1 C1 fixture drafts (month-format, wrong-month), then a seeded generator over the course-section layouts
// security.course_section_term_proof_v1 reads (sections, boundaries, deny words, identity and table lines, separators, row orders, stop lines,
// dated rows in each configured format, month-only rows with month_format, other months, unknown rows, several sections).

// the language a layout's dates are printed in: configuration (all.month_names, all.month_abbreviations, all.day_ordinal_suffixes)
export const ENGLISH = {
  'all.month_names': ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'],
  'all.month_abbreviations': ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'],
  'all.day_ordinal_suffixes': ['1=st', '2=nd', '3=rd', '21=st', '22=nd', '23=rd', '31=st', '*=th'],
}
// the live global intakes.date_formats (20 Dec 2026) and the two provider variants
export const DATE_FORMATS = ['FMDD FMMonth YYYY', 'DD FMMonth YYYY', 'FMMonth FMDD, YYYY', 'FMDD Mon YYYY', 'DD Mon YYYY']
const VARIANTS = [[...DATE_FORMATS, 'FMDDth FMMonth YYYY'], [...DATE_FORMATS, 'DD-FMMonth-YYYY']]

const LAYOUT = ['open=Example section for international applicants', 'close=Course code', 'identity=Registry code', 'table=Start dates',
  'stop=Language requirements', 'deny=not available', 'separator= — ', 'row_order=term_date', 'non_target=T9', 'term=T1', 'term=T2', 'term=T3', 'term=T9']

/** S3-Build QA-1 term fixtures: month_format binds March 2027 with no day; a conflicting month gives no join. */
export const S3_TERM = {
  'month-format': { expected: [['T1', '2027-03', null]], layout: [...LAYOUT, 'month_format=FMMonth'], input: { code: '990001A', terms: ['T1'], start: '2027-03-01' },
    text: ['Example course page', 'Example section for international applicants', 'Start dates', 'T1 — March', 'Registry code', '990001A', 'Course code', 'Other text'].join('\n') },
  'wrong-month': { expected: [], hold: 'different_start', layout: [...LAYOUT, 'month_format=FMMonth'], input: { code: '990001A', terms: ['T1'], start: '2027-03-01' },
    text: ['Example course page', 'Example section for international applicants', 'Start dates', 'T1 — April', 'Registry code', '990001A', 'Course code', 'Other text'].join('\n') },
}

function prng(seed) { let s = seed >>> 0; return () => { s = (s * 1664525 + 1013904223) >>> 0; return s / 2 ** 32 } }
const pick = (r, a) => a[Math.floor(r() * a.length)]
const M = ENGLISH['all.month_names'], S = ENGLISH['all.month_abbreviations']
const sfx = (d) => ({ 1: 'st', 2: 'nd', 3: 'rd', 21: 'st', 22: 'nd', 23: 'rd', 31: 'st' }[d] ?? 'th')

export function generate(n = 300, seed = 20261221) {
  const r = prng(seed), out = []
  for (let k = 0; k < n; k++) {
    const y = pick(r, [2027, 2028]), mo = 1 + Math.floor(r() * 12), d = 1 + Math.floor(r() * 28)
    const start = `${y}-${String(mo).padStart(2, '0')}-${String(d).padStart(2, '0')}`
    const order = r() < 0.8 ? 'term_date' : 'date_term'
    const monthFormats = r() < 0.5 ? [] : [pick(r, ['FMMonth', 'Month', 'Mon', 'MONTH', 'mon', 'FMMonth', r() < 0.1 ? 'DD Month' : 'FMMonth'])]
    const layout = [...LAYOUT.filter((x) => !x.startsWith('row_order')), `row_order=${order}`, ...monthFormats.map((m) => `month_format=${m}`)]
    if (r() < 0.2) layout.push('separator=: ')
    const code = `99${String(1000 + k).slice(-4)}${pick(r, ['A', 'B', 'K'])}`
    const terms = r() < 0.7 ? ['T1'] : r() < 0.8 ? ['T1', 'T2'] : ['T9']
    const dateText = (yy, mm, dd) => {
      const v = r()
      if (v < 0.2) return `${dd} ${M[mm - 1]} ${yy}`
      if (v < 0.35) return `${String(dd).padStart(2, '0')} ${M[mm - 1]} ${yy}`
      if (v < 0.5) return `${M[mm - 1]} ${dd}, ${yy}`
      if (v < 0.6) return `${dd} ${S[mm - 1]} ${yy}`
      if (v < 0.65) return `${dd}${sfx(dd)} ${M[mm - 1]} ${yy}`
      if (v < 0.7) return `${String(dd).padStart(2, '0')}-${M[mm - 1]}-${yy}`
      if (v < 0.85) return pick(r, [M[mm - 1], S[mm - 1], M[mm - 1].toUpperCase()])
      if (v < 0.9) return `${dd}/${mm}/${yy}`
      return pick(r, ['To be confirmed', '31 February 2027', `${M[mm - 1]}  ${dd},  ${yy}`, `  ${dd} ${M[mm - 1]} ${yy}  `])
    }
    const row = (t) => {
      const sameDay = r() < 0.75
      const mm = sameDay ? mo : 1 + ((mo + Math.floor(r() * 11)) % 12), dd = sameDay ? d : 1 + Math.floor(r() * 28)
      const dt = dateText(y, mm, dd), sep = layout.includes('separator=: ') && r() < 0.3 ? ': ' : ' — '
      return order === 'term_date' ? `${t}${sep}${dt}` : `${dt}${sep}${t}`
    }
    const section = () => {
      const lines = ['Example section for international applicants', ...(r() < 0.1 ? ['This is not available in some places'] : []), 'Start dates']
      for (const t of ['T1', 'T2', 'T3', ...(r() < 0.1 ? ['T9'] : []), ...(r() < 0.05 ? ['T7'] : [])].filter(() => r() < 0.85)) lines.push(row(t))
      if (r() < 0.1) lines.push('', row('T1'))
      if (r() < 0.08) lines.splice(3, 0, 'Language requirements')
      if (r() < 0.06) lines.push('T1 without a separator')
      lines.push(r() < 0.05 ? 'registry code ' : 'Registry code', r() < 0.05 ? '990000Z' : code)
      if (r() < 0.92) lines.push('Course code')
      return lines
    }
    const text = ['Example course page', ...section(), ...(r() < 0.12 ? section() : []), ...(r() < 0.05 ? ['Registry code', code] : []), 'Footer'].join(r() < 0.1 ? '\r\n' : '\n')
    const formats = r() < 0.7 ? DATE_FORMATS : pick(r, VARIANTS)
    out.push({ id: `term-${k}`, layout, formats, input: { code: r() < 0.03 ? ' ' : code, terms, start: r() < 0.02 ? null : start }, text })
  }
  return out
}
