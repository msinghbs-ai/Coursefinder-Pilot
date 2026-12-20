// Untether-Core C1 band ladder: invented pages (no university's words) and today's readers of the same tables, loaded as they are checked in.
// Today's readers of a ladder or board table are:
//   - English: security.engine_english_policy_observation_v1 (md5 5b8276925fc1cebe078d5929d5c155c8, read-only 21 Dec 2026), its quoted-table-row
//     branch: a row's cells take the roles of the header line within the ten lines above it with the same number of cells (english.
//     observation_table_headers on the lower-case header, the alphabetically first role); every role cell must be a number or the row gives nothing;
//     a minimum for every band is read from the row with english.observation_minimum_patterns when no min_each column gives one. observationRow
//     below is that branch, line for line, run on the page's table rows as pipe lines; S1-Build may instead pass the function's own output per row.
//   - Boards: coverage-sweep/entry-html-table.ts htmlTableGrid (today's grid of an HTML table) and entry-cells.ts entryCellMinimum on each cell, with
//     aer.minimum_patterns and aer.grade_scale_patterns set by entryMinimumsUse, as the AER table readers do.
import { execFileSync } from 'node:child_process'
import { mkdtempSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const ESBUILD = (root) => resolve(root, 'node_modules/.bin/esbuild')
/** entry-html-table.ts htmlTableGrid, entry-cells.ts entryCellMinimum and entryMinimumsUse, and d74-proof.ts pgRegex, bundled exactly as checked in. */
export async function loadToday(root = process.cwd()) {
  const t = mkdtempSync(join(tmpdir(), 'c1-ladder-today-'))
  const cs = resolve(root, 'supabase/functions/coverage-sweep')
  const entry = join(t, 'entry.ts')
  writeFileSync(entry, [`export { htmlTableGrid } from ${JSON.stringify(join(cs, 'entry-html-table.ts'))};`,
    `export { entryCellMinimum, entryMinimumsUse } from ${JSON.stringify(join(cs, 'entry-cells.ts'))};`, `export { pgRegex } from ${JSON.stringify(join(cs, 'd74-proof.ts'))};`].join('\n'))
  execFileSync(ESBUILD(root), [entry, '--bundle', '--format=esm', '--platform=neutral', `--outfile=${join(t, 'today.mjs')}`], { stdio: 'pipe' })
  return import(join(t, 'today.mjs'))
}

/**
 * The quoted-table-row branch of security.engine_english_policy_observation_v1 for one pipe row of a page's text: { overall, min_each, bands } or
 * null (the function returns nothing). Roles from the header line within ten lines above with the same number of non-empty cells.
 */
export function observationRow(lines, rowIndex, rules, pgRegex) {
  const low = (s) => s.replace(/\s+/g, ' ').trim().toLowerCase()
  const cellsOf = (l) => l.split('|').map((x) => x.trim()).filter((x) => x !== '')
  // the function is asked for one test and returns nothing unless the row names exactly that test (ref.english_tests there; english.tests here)
  const words = ' ' + low(lines[rowIndex]).replace(/[^\p{L}\p{N}]+/gu, ' ').trim() + ' '
  const named = (rules['english.tests'] || []).filter((t) => words.includes(' ' + low(t).replace(/[^\p{L}\p{N}]+/gu, ' ').trim() + ' '))
  if (named.length !== 1) return null
  const cells = cellsOf(low(lines[rowIndex]))
  if (cells.length < 3) return null
  const roles = (rules['english.observation_table_headers'] || []).filter((r) => r.indexOf('=') > 0)
  const NUM = '([0-9]+(?:[.][0-9]+)?)'
  let total = null, floor = null; const bands = {}
  for (let j = rowIndex - 1; j >= Math.max(0, rowIndex - 10); j--) {
    const hdr = cellsOf(low(lines[j]))
    if (hdr.length !== cells.length) continue
    const mapped = {}
    hdr.forEach((h, k) => {
      const hit = roles.filter((r) => { const rx = pgRegex(r.slice(r.indexOf('=') + 1), false, false); return rx && rx.test(h) }).map((r) => r.slice(0, r.indexOf('='))).sort()
      if (hit.length) mapped[k] = hit[0]
    })
    if (!Object.keys(mapped).length) continue
    for (const [k, role] of Object.entries(mapped)) {
      if (!/^[0-9]+(?:[.][0-9]+)?$/.test(cells[k])) return null
      if (role === 'overall') total = Number(cells[k]); else if (role === 'min_each') floor = Number(cells[k]); else bands[role] = Number(cells[k])
    }
    break
  }
  if (total === null) return null  // a row with no overall gives nothing from this branch (the function then reads overall wording, not a table)
  if (floor === null) {
    const found = new Set()
    for (const p of rules['english.observation_minimum_patterns'] || []) {
      const rx = pgRegex(p.split('{n}').join(NUM), false, true)
      if (!rx) continue
      for (const m of low(lines[rowIndex]).matchAll(rx)) found.add(m[1])
    }
    if (found.size > 1) return null
    if (found.size === 1) floor = Number([...found][0])
  }
  return { overall: total, min_each: floor, bands }
}

export const page = (body) => `<!doctype html><html><head><title>Example page</title></head><body><main><h1>Example page</h1>${body}</main></body></html>`
// the global English rows as the register holds them (read-only, 21 Dec 2026), with invented test names: the operation reads only what the keys give
export const RULES = {
  'english.observation_table_headers': ['overall=^(?:overall|total)(?: score)?$', 'listening=^listening$', 'reading=^reading$', 'writing=^writing$', 'speaking=^speaking$'],
  'english.observation_minimum_patterns': ['(?:no (?:individual )?(?:score|band|component) (?:below|less than|lower than)|minimum(?: score)? in each (?:band|component)(?: of)?)[ :]+{n}',
    'no (?:individual )?(?:sub-?band|sub-?score|skill|section)(?: score)? (?:below|less than|lower than)[ :]+{n}'],
  'english.tests': ['Alpha Test', 'Beta Test'],
  'english.non_academic_patterns': ['general training'],
  'english.exclude_patterns': ['english pathway'],
  'english.mention_patterns_ielts': ['\\mAlpha\\M'],
  'english.mention_patterns_pte': ['\\mBeta\\M'],
  'english.overall_range': [4, 9],
  'english.pte_range': [10, 90],
}
// the global AER rows as the register holds them (read-only, 21 Dec 2026)
export const AER = {
  'aer.minimum_patterns': ['gpa=\\bGPA\\s*(?:of\\s*)?(?:at least\\s*)?(\\d+(?:\\.\\d{1,2})?)', 'gpa=\\b(\\d{1,2}(?:\\.\\d{1,2})?)\\s*GPA\\b',
    'percentage=\\b(?:(?:an?\\s+)?(?:overall\\s+|minimum\\s+|average\\s+|aggregate\\s+|final\\s+)*(?:grade|mark|pass|average|score|result|percentage)\\s+(?:average\\s+)?(?:of\\s+)?)?(?:at least\\s+)?(\\d{1,3}(?:\\.\\d{1,2})?)\\s?(?:%|per\\s?cent\\b)(?:\\s+(?:average|overall|aggregate))?',
    'points=\\b(?:(?:a\\s+)?(?:minimum\\s+|overall\\s+|total\\s+)*score\\s+of\\s+|(?:minimum\\s+of\\s+)?)(\\d{1,2}(?:\\.\\d)?)\\s+points?\\b'],
  'aer.grade_scale_patterns': ['percentage=\\s?(?:%|per\\s?cent\\b)', 'out_of=\\s*\\(?\\s*(?:out of|\\/)\\s*(\\d+(?:\\.\\d+)?)\\s*\\)?'],
}

const HEAD = '<tr><th>Test</th><th>Overall</th><th>Listening</th><th>Reading</th><th>Writing</th><th>Speaking</th></tr>'
const tr = (...c) => `<tr>${c.map((x) => `<td>${x}</td>`).join('')}</tr>`
const md = (rows) => rows.map((r) => `| ${r.join(' | ')} |`).join('\n')
const MDHEAD = ['Test', 'Overall', 'Listening', 'Reading', 'Writing', 'Speaking']
/** [id, text, content type, field] */
export const CASES = [
  ['ladder-html', page(`<h2>English requirements</h2><table>${HEAD}${tr('Alpha Test Academic', '6.5', '6.0', '6.0', '6.0', '6.0')}${tr('Beta Test Academic', '58', '50', '50', '50', '50')}</table>`), 'text/html', 'english'],
  ['ladder-md', `# English requirements\n\n${md([MDHEAD, ['---', '---', '---', '---', '---', '---'], ['Alpha Test Academic', '6.5', '6.0', '6.0', '6.0', '6.0'], ['Beta Test Academic', '58', '50', '50', '50', '50']])}\n`, 'text/markdown', 'english'],
  ['every-band', page(`<table><tr><th>Test</th><th>Overall</th></tr>${tr('Alpha Test Academic', '6.5, no band below 6.0')}</table>`), 'text/html', 'english'],
  ['out-of-range', page(`<table>${HEAD}${tr('Alpha Test Academic', '9.5', '6.0', '6.0', '6.0', '6.0')}${tr('Beta Test Academic', '58', '50', '50', '50', '50')}</table>`), 'text/html', 'english'],
  ['non-academic', page(`<table>${HEAD}${tr('Alpha Test General Training', '6.0', '5.5', '5.5', '5.5', '5.5')}${tr('Alpha Test Academic', '6.5', '6.0', '6.0', '6.0', '6.0')}</table>`), 'text/html', 'english'],
  ['not-a-number', page(`<table>${HEAD}${tr('Alpha Test Academic', 'see the note', '6.0', '6.0', '6.0', '6.0')}${tr('Beta Test Academic', '58', '50', '50', '50', '50')}</table>`), 'text/html', 'english'],
  ['two-tests', page(`<table>${HEAD}${tr('Alpha Test or Beta Test', '6.5', '6.0', '6.0', '6.0', '6.0')}</table>`), 'text/html', 'english'],
  ['merged-hidden', page(`<table>${HEAD}<tr><td rowspan="2">Alpha Test Academic</td><td>6.5</td><td>6.0</td><td>6.0</td><td>6.0</td><td>6.0</td></tr><tr style="display:none"><td>7.0</td><td>6.5</td><td>6.5</td><td>6.5</td><td>6.5</td></tr></table>`), 'text/html', 'english'],
  ['prose', page('<h2>English requirements</h2><p>Alpha Test Academic overall 6.5 with no band below 6.0.</p>'), 'text/html', 'english'],
  ['boards-html', page(`<table><tr><th>Course</th><th>Board One</th><th>Board Two</th><th>Board Three</th></tr>${tr('Course A', 'A minimum score of 30 points', '75%', '')}${tr('Course B', '', 'an average of 80%', 'GPA of 3.0')}${tr('Course C', 'Interview', '', '')}</table>`), 'text/html', 'aer'],
  ['boards-md', `# Entry\n\n${md([['Course', 'Board One', 'Board Two'], ['---', '---', '---'], ['Course A', 'A minimum score of 30 points', '75%'], ['Course B', '', 'GPA of 3.0']])}\n`, 'text/markdown', 'aer'],
]
