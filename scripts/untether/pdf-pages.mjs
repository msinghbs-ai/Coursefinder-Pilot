// Untether-Equivalence (UNTETHER-01 phase 4; COORD-S1 release 148 item 4, seventh part): the PDF page reader step. A pinned stored PDF is read
// into positioned pages exactly as the reader container reads it: unpdf's document proxy (the version server.ts imports, never another) and the
// image's own pdf.ts pdfPages, bounded by the page allowance the caller sends (the setting entry.pdf_max_pages). The runner hands those pages to
// the pdf_cell_grid harness, so the operation and today's reader (server.ts pdfTablesScoped) read the same pages. Nothing is written or fetched here:
// the bytes are the stored copy the runner has already checked against its signed hash.
import fs from 'node:fs'
import { resolve } from 'node:path'
import { createHash } from 'node:crypto'
import { loadToday } from '../../cloudflare/reader-burst/test/c1/pdf-cell-corpus.mjs'

const SERVER = 'cloudflare/reader-burst/container/server.ts'
/** The unpdf version the container image imports (server.ts `npm:unpdf@<version>`), or null when it cannot be read. */
export function containerUnpdf(root = process.cwd()) {
  const m = fs.readFileSync(resolve(root, SERVER), 'utf8').match(/from "npm:unpdf@([0-9]+\.[0-9]+\.[0-9]+)"/)
  return m ? m[1] : null
}
/** The extractor's digest, pinned in the pdf_cell_grid manifest (global.extractor): the unpdf version and pdf.ts as checked in. */
export function extractorDigest(version, root = process.cwd()) {
  const pdfTs = createHash('sha256').update(fs.readFileSync(resolve(root, 'supabase/functions/coverage-sweep/pdf.ts'))).digest('hex')
  return createHash('sha256').update(`unpdf@${version}\npdf.ts@${pdfTs}`).digest('hex')
}
/**
 * The container's PDF extraction in this runner: { positioned(bytes, maxPages) → { numPages, pages }, extractor, T }. Refuses (throws) unless the
 * installed unpdf is the version the container imports, so the pages can never come from another extractor.
 */
export async function pdfReader({ root = process.cwd(), T } = {}) {
  const want = containerUnpdf(root)
  let have = null
  try { have = JSON.parse(fs.readFileSync(resolve(root, 'node_modules/unpdf/package.json'), 'utf8')).version } catch { /* not installed */ }
  if (!want || have !== want) throw Error(`the PDF page extractor must be unpdf ${want ?? '(unreadable in server.ts)'} as the container imports it; found ${have ?? 'none'}`)
  const { getDocumentProxy, getResolvedPDFJS } = await import('unpdf')
  T = T ?? await loadToday(root)
  const positioned = async (bytes, maxPages) => {
    const doc = await getDocumentProxy(new Uint8Array(bytes))
    const { OPS } = await getResolvedPDFJS()
    return { numPages: doc.numPages, pages: await T.pdfPages(doc, OPS, maxPages) }
  }
  return { positioned, extractor: extractorDigest(have, root), T }
}
