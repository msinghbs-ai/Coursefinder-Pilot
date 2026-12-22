// Untether-Core C1 labelled value: invented pages (no university's words, amounts or currencies: Z$ and Y$ are made up) and today's readers that read
// the same rule keys, loaded as they are in coverage-sweep: ondemand.ts prepareText (the page text) and feeAmount (a printed amount), and d74-proof.ts
// durationChecks and deliveryChecks (all.duration_* and all.delivery_*). All are pure TypeScript readers, so the comparison runs them on the same bytes.
import { execFileSync } from 'node:child_process'
import { mkdtempSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const ESBUILD = (root) => resolve(root, 'node_modules/.bin/esbuild')
/** ondemand.ts and d74-proof.ts, bundled exactly as checked in. */
export async function loadToday(root = process.cwd()) {
  const t = mkdtempSync(join(tmpdir(), 'c1-lv-today-'))
  const dir = resolve(root, 'supabase/functions/coverage-sweep')
  writeFileSync(join(t, 'today.ts'), `export { prepareText, feeAmount } from ${JSON.stringify(join(dir, 'ondemand.ts'))};\nexport { durationChecks, deliveryChecks } from ${JSON.stringify(join(dir, 'd74-proof.ts'))};\n`)
  execFileSync(ESBUILD(root), [join(t, 'today.ts'), '--bundle', '--format=esm', '--platform=neutral', `--outfile=${join(t, 'today.mjs')}`], { stdio: 'pipe' })
  return import(join(t, 'today.mjs'))
}

export const page = (body) => `<!doctype html><html><head><title>Example page</title><style>.x{}</style></head><body><h1>Example page</h1>${body}</body></html>`

// invented rules, written as PostgreSQL patterns (as the live rows are), so each case also proves the exact translation
export const RULES = {
  'fees.autobuild_label_patterns': ['\\mtuition\\M'],
  'intakes.autobuild_label_patterns': ['\\mstart[[:space:]]+dates?\\M'],
  'fees.amount_forms': ['{trim}', '{trim}.00'],
  'fees.currency_patterns': ['ZZD=(?<![[:alpha:]])Z[$]', 'YYD=(?<![[:alpha:]])Y[$]'],
  'fees.basis_patterns': ['per[[:space:]]+year'],
  'all.duration_patterns': ['([0-9]+(?:[.][0-9]+)?)[[:space:]]+(years?|months?)[[:space:]]+full-time'],
  'all.duration_unit_words': ['year=years', 'years=years', 'month=months', 'months=months'],
  'all.delivery_patterns': ['\\m(on campus|online|blended|evening)[[:space:]]+study\\M'],
  'all.delivery_mode_words': ['on campus=on_campus', 'online=online'],
  'all.delivery_exclude_patterns': ['\\mblended\\M'],
}

const FEE = 'Z$24,000 per year'
// [id, text, content type, what the case shows]
export const CASES = [
  ['same-line', page(`<p>Tuition fee: ${FEE}</p>`), 'text/html', 'LV1 label then value on one line'],
  ['two-cell', page(`<table><tr><th>Tuition fee</th><td>${FEE}</td></tr></table>`), 'text/html', 'LV1 a label cell and its value cell'],
  ['next-line', page(`<p><strong>Tuition fee</strong></p><p>${FEE}</p>`), 'text/html', 'LV1 a label line and its value line'],
  ['definition', page(`<dl><dt>Tuition fee</dt><dd>${FEE}</dd></dl>`), 'text/html', 'LV1 a definition list'],
  ['two-labels', page('<p>Tuition fee: 12,000</p><p>Tuition (part-time): 24,000</p>'), 'text/html', 'LV2 two matching labels: both, no currency guessed'],
  ['neighbour-only', page('<p>Tuition fee</p><p>Parking: Z$12</p><p>Library: Z$30</p>'), 'text/html', 'a neighbouring unrelated label supplies nothing'],
  ['two-amounts', page('<p>Tuition fee: Z$12,000 per semester (Y$24,000 per year)</p>'), 'text/html', 'LV2 and LV3 two amounts, each with its own currency'],
  ['currency-conflict', page('<p>Tuition fee (Z$ or Y$): 24,000</p>'), 'text/html', 'LV3 two currencies printed together: none chosen'],
  ['no-form', page('<p>Tuition fee: on application</p><p>Tuition fee: Z$24,000.50</p>'), 'text/html', 'LV3 no amount form: nothing read, the label is reported'],
  ['entities', page('<p>Tuition&nbsp;fee:&nbsp;Z&#36;24&nbsp;000 per&nbsp;year</p>'), 'text/html', 'entities and no-break spaces, read as text-prep-v3 reads them'],
  ['year-number', page('<p>Tuition fee: Z$24,000 (2027)</p>'), 'text/html', 'a printed number that fits a form is a candidate; choosing is the validator\'s (C3)'],
  ['start-dates', page('<p>Start dates: February and July</p>'), 'text/html', 'a text label (intakes.autobuild_label_patterns)'],
  ['durations', page('<p>Study 3 years full-time.</p><p>Or 18 months full-time at a faster pace.</p>'), 'text/html', 'LV4 two durations, printed number and unit kept'],
  ['delivery', page('<p>Choose on campus study or online study.</p><p>Blended study is not offered.</p><p>Evening study runs weekly.</p>'), 'text/html', 'delivery modes, an excluded quote and an unmapped mode'],
  ['scripted', page('<script>var x = "<p>Tuition fee: Z$1</p>"</script><!-- <p>Tuition fee: Z$2</p> --><p>Tuition fee: Z$3,000</p>'), 'text/html', 'scripts and comments are never read'],
  ['nested-row', page('<table><tr><td><p>Tuition fee</p></td><td><span>Z$24,000</span> <em>per year</em></td></tr></table>'), 'text/html', 'block tags inside a row cell stay one line (text-prep-v3)'],
  ['markdown', '# Example page\n\n| Tuition fee | Z$24,000 per year |\n|---|---|\n\n**Start dates:** February and July\n\nStudy 3 years full-time.\n', 'text/markdown', 'a markdown capture: a table row and emphasis'],
  ['none', page('<p>No labelled values here.</p>'), 'text/html', 'nothing to read: a hold'],
]
