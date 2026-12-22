// Untether-Core C1 list: invented pages (no university's words) and today's readers of the same lists, loaded as they are in coverage-sweep.
// Today's list reads are catalogue.ts (awardSections: a list item naming an award code is one award) and the band-list wording of the database
// functions security.ielts_named_block_v1 and security.english_test_named_block_v1 (a run of band words joined by english.band_list_connectors,
// built with security.reader_rule_regex_v1(…, 'alternation')). central.ts reads a site map's link list, not a page's list: the C1 items carry their
// links in the form its scorer takes. All are pure readers, so the comparison runs them on the same bytes instead of recording goldens.
import { execFileSync } from 'node:child_process'
import { mkdtempSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const ESBUILD = (root) => resolve(root, 'node_modules/.bin/esbuild')
/** catalogue.ts, central.ts, extract.ts htmlToText and d74-proof.ts pgRegex, bundled exactly as checked in. */
export async function loadToday(root = process.cwd()) {
  const t = mkdtempSync(join(tmpdir(), 'c1-list-today-'))
  const cs = resolve(root, 'supabase/functions/coverage-sweep')
  const entry = join(t, 'entry.ts')
  writeFileSync(entry, [`export { awardSections } from ${JSON.stringify(join(cs, 'catalogue.ts'))};`, `export { centralCandidates } from ${JSON.stringify(join(cs, 'central.ts'))};`,
    `export { htmlToText } from ${JSON.stringify(join(cs, 'extract.ts'))};`, `export { pgRegex } from ${JSON.stringify(join(cs, 'd74-proof.ts'))};`].join('\n'))
  execFileSync(ESBUILD(root), [entry, '--bundle', '--format=esm', '--platform=neutral', `--outfile=${join(t, 'today.mjs')}`], { stdio: 'pipe' })
  return import(join(t, 'today.mjs'))
}

export const page = (body) => `<!doctype html><html><head><title>Example page</title><style>.x{}</style></head><body><main><h1>Example page</h1>${body}</main></body></html>`
// english.band_list_connectors exactly as its one global row holds it (read-only, 21 Dec 2026); all.section_heading_patterns is not registered yet
// (op 4 asks S1-Build to register it with no value), so these two headings are invented
export const RULES = { 'english.band_list_connectors': ['\\s*,\\s*(?:and\\s+)?', '\\s+and\\s+', '\\s*&\\s*'], 'all.section_heading_patterns': ['^Things to bring', '^Steps\\b'] }
// the band words the database functions hold (cnc); the comparison passes them, the operation never sees them
export const BAND_WORDS = ['listening', 'reading', 'writing', 'speaking']

const ITEMS = ['Photo identity', 'Two references', 'A short statement']
// [id, text, content type, what the case shows]
export const CASES = [
  ['bullets-html', page(`<h2>Things to bring</h2><ul>${ITEMS.map((x) => `<li>${x}</li>`).join('')}</ul>`), 'text/html', 'LI1 bulleted'],
  ['numbered-html', page(`<h2>Things to bring</h2><ol>${ITEMS.map((x) => `<li>${x}</li>`).join('')}</ol>`), 'text/html', 'LI1 numbered'],
  ['bullets-md', `# Things to bring\n\n${ITEMS.map((x) => `- ${x}`).join('\n')}\n`, 'text/markdown', 'LI1 Markdown bullets'],
  ['numbered-md', `# Things to bring\n\n${ITEMS.map((x, i) => `${i + 1}. ${x}`).join('\n')}\n`, 'text/markdown', 'LI1 Markdown numbers'],
  ['paren-md', `# Things to bring\n\n${ITEMS.map((x, i) => `${i + 1}) ${x}`).join('\n')}\n`, 'text/markdown', 'LI1 Markdown numbers with a parenthesis'],
  ['omitted-close', page(`<h2>Things to bring</h2><ul>${ITEMS.map((x) => `<li>${x}`).join('\n')}</ul>`), 'text/html', 'LI1 items whose </li> is omitted'],
  ['nested-html', page(`<h2>Steps</h2><ol><li>Prepare<ul><li>Gather papers<ul><li>Copies certified</li></ul></li><li>Book a time</li></ul> then wait</li><li>Submit</li></ol>`), 'text/html', 'LI3 three levels, a tail'],
  ['nested-md', `## Steps\n\n1. Prepare\n   - Gather papers\n     - Copies certified\n   - Book a time\n2. Submit\n`, 'text/markdown', 'LI3 three levels in Markdown'],
  ['inline-html', page(`<h2>Things to bring</h2><p>Bring photo identity, two references and a short statement</p><h2>Elsewhere</h2><p>Red, green and blue</p>`), 'text/html', 'LI2 inline, selected heading only'],
  ['inline-item', page(`<h2>Steps</h2><ul><li>Alpha, beta &amp; gamma</li><li>Delta and epsilon</li><li>Zeta</li></ul>`), 'text/html', 'LI2 an item cut into parts'],
  ['inline-md', `# Things to bring\n\nPhoto identity, two references and a short statement\n\n# Elsewhere\n\nRed, green and blue\n`, 'text/markdown', 'LI2 inline in Markdown'],
  ['entities', page(`<h2>Things to bring</h2><ul><li>Photo&nbsp;identity &amp; a copy</li><li><a href="/forms?a=1&amp;b=2">The <em>main</em> form</a></li></ul>`), 'text/html', 'entities and a link'],
  ['bold-label', page(`<p><strong>Things to bring</strong></p><ul>${ITEMS.map((x) => `<li>${x}</li>`).join('')}</ul>`), 'text/html', 'a bold paragraph is the heading'],
  ['scripted', page(`<!-- <ul><li>Hidden in a comment</li></ul> --><script>var x = "<ul><li>Hidden in a script</li></ul>"</script><h2>Things to bring</h2><ul><li>Shown</li></ul>`), 'text/html', 'comments and scripts are not read'],
  ['unclosed', page(`<h2>Steps</h2><ul><li>One<li>Two`), 'text/html', 'a list never closed is incomplete'],
  ['coded-awards', page(`<h2>Awards</h2><ul><li>Example Merit Award (ZZAA1001) worth 20 per cent</li><li>Example Access Award (ZZAA1002) worth 10 per cent</li></ul>`), 'text/html', 'catalogue.ts: one award per coded list item'],
  ['coded-nested', page(`<h2>Awards</h2><ul><li>Example group<ul><li>Example Merit Award (ZZAA1003) worth 20 per cent</li></ul></li><li>Example Access Award (ZZAA1004) worth 10 per cent</li></ul>`), 'text/html', 'catalogue.ts merges a nested item into its parent'],
  ['bands', page(`<h2>English</h2><p>An overall score of 6.5 with 6.0 in each of the three components of listening, reading and writing.</p><ul><li>No less than 5.5 in speaking &amp; writing</li></ul>`), 'text/html', 'the band list the database functions read'],
  ['thematic-md', `# Steps\n\n- One\n- Two\n\n***\n\n- Three\n`, 'text/markdown', 'a thematic break ends a list'],
]
