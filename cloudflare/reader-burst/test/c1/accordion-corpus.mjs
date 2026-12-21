// Untether-Core C1 accordion: invented pages (no university's words) and today's accordion reader, loaded as it is in coverage-sweep.
// Today's baseline is a pure TypeScript reader (provider-document-structure.ts providerDocumentStructure: its <details> accordions), so the
// comparison runs it on the same bytes instead of recording goldens from the database.
import { execFileSync } from 'node:child_process'
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const ESBUILD = (root) => resolve(root, 'node_modules/.bin/esbuild')
/** provider-document-structure.ts, bundled with the coverage-sweep readers it imports, exactly as checked in. */
export async function loadToday(root = process.cwd()) {
  const t = mkdtempSync(join(tmpdir(), 'c1-acc-today-'))
  execFileSync(ESBUILD(root), [resolve(root, 'supabase/functions/coverage-sweep/provider-document-structure.ts'), '--bundle', '--format=esm', '--platform=neutral',
    `--outfile=${join(t, 'pds.mjs')}`], { stdio: 'pipe' })
  return import(join(t, 'pds.mjs'))
}

export const page = (body) => `<!doctype html><html><head><title>Example page</title><style>.x{}</style></head><body><h1>Example page</h1>${body}</body></html>`
export const det = (summary, body, open = false) => `<details${open ? ' open' : ''}><summary>${summary}</summary>${body}</details>`
export const aria = (id, heading, body, hidden = true) =>
  `<h3><button aria-expanded="${hidden ? 'false' : 'true'}" aria-controls="${id}">${heading}</button></h3><div id="${id}" role="region"${hidden ? ' hidden' : ''}><p>${body}</p></div>`

// [id, html, what the case shows]
export const CASES = [
  ['collapsed', page(det('Entry requirements', '<p>Completion of an example certificate &amp; a <b>minimum</b> result.</p>')), 'AC1 collapsed details'],
  ['expanded', page(det('Entry requirements', '<p>Completion of an example certificate &amp; a <b>minimum</b> result.</p>', true)), 'AC1 the same panel open'],
  ['two-panels', page(det('Entry requirements', '<p>Alpha text.</p>') + '<p>Between.</p>' + det('Fees&nbsp;and costs', '<ul><li>One</li><li>Two</li></ul>')), 'two panels in order'],
  ['nested', page(det('Admission', '<p>Intro.</p>' + det('Entry requirements', '<p>Inner text.</p>') + det('Other notes', '<p>Second inner.</p>'))), 'AC2 nesting'],
  ['aria-hidden', page(aria('p1', 'Entry requirements', 'Hidden panel words.') + aria('p2', 'How to apply', 'Shown panel words.', false)), 'AC1 ARIA panels hidden and shown'],
  ['body-words', page(det('How to apply', '<p>Entry requirements are listed on another page.</p>') + det('Entry requirements', '<p>Body.</p>')), 'AC3 body words never select'],
  ['scripted', page('<script>var x = "<details><summary>Entry requirements</summary>fake</details>"</script><!-- <details><summary>Old</summary>gone</details> -->' + det('Entry requirements', '<p>Real.</p>')), 'scripts and comments are not read'],
  ['empty-body', page(det('Entry requirements', '  ') + det('Notes', '<p>Kept.</p>')), 'an empty panel is not a section'],
  ['unclosed', page('<details><summary>Entry requirements</summary><p>Never closed.</p>'), 'an unclosed panel: incomplete'],
  ['none', page('<p>No collapsible sections here.</p>'), 'no sections'],
]
export const HEADING_RULES = { 'aer.heading_sections': ['start=Entry requirements', 'start_prefix=Entry requirements —', 'stop=How to apply'] }
