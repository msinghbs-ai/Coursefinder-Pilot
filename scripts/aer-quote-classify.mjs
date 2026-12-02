// CF-247 s1488 (2 Dec 2026, S2-Build; Platform Admin prompt 20:13 AEDT "Reader, Parser & Row-Rule Fixes", reason 1 "dropped printed requirements"):
// runs the coverage-sweep worker's read-only mode aer_quote_classify (s1487, worker v1.0.86) across every refused course read with a quote_not_on_page
// drop, page by page (keyset by item id), and adds up the classes: per dropped quote and per distinct course read. No model call, no web fetch, no
// write: the worker reads the stored copies and returns counts; this script only reads. Argument 1: the page size (1 to 60). Argument 2: the most pages.
import fs from 'node:fs'
import { need, worker, summary } from './boost-live-lib.mjs'
need()
const size = Math.min(Math.max(Number(process.argv[2]) || 40, 1), 60)
const maxPages = Math.min(Math.max(Number(process.argv[3]) || 40, 1), 200)
const classes = ['on_page_text', 'ellipsis_in_order', 'removed_block', 'near_words', 'not_on_page']
const drops = Object.fromEntries(classes.map((k) => [k, 0])), items = { ...drops }, samples = Object.fromEntries(classes.map((k) => [k, []]))
let after = 0, pages = 0, read = 0, provable = 0, noCopy = 0, failed = 0, worker_ = null
while (pages < maxPages) {
  const res = await worker(`jsonb_build_object('mode', 'aer_quote_classify', 'limit', ${size}, 'after', ${after})`)
  if (res.mode !== 'aer_quote_classify' || res.ok !== true) throw Error(`the worker did not answer in mode aer_quote_classify: ${JSON.stringify(res).slice(0, 300)}`)
  pages++; worker_ = res.worker
  read += res.items; provable += res.items_all_provable; noCopy += res.no_copy; failed += res.failed
  for (const k of classes) { drops[k] += res.drops?.[k] || 0; items[k] += res.items_by_class?.[k] || 0; for (const s of res.samples?.[k] || []) if (samples[k].length < 8) samples[k].push(s) }
  if (!res.next_after || res.items < size) break
  after = res.next_after
}
const out = { at: new Date().toISOString(), worker: worker_, pages, refused_reads: read, items_all_provable: provable, no_copy: noCopy, failed, drops, items_by_class: items, samples }
fs.mkdirSync('out', { recursive: true }); fs.writeFileSync('out/aer-quote-classify.json', JSON.stringify(out, null, 1))
const total = Object.values(drops).reduce((a, b) => a + b, 0)
await summary(`### AER quote_not_on_page classes (read only)\n\n${read} refused course reads in ${pages} page(s); ${total} dropped quotes; ${provable} reads whose every drop is on the page text or ellipsis fragments in order; ${noCopy} without a stored copy; ${failed} not read. Worker ${worker_}. No model call, no fetch, no write.\n\n| Class | Dropped quotes | Distinct reads |\n|---|---|---|\n${classes.map((k) => `| ${k} | ${drops[k]} | ${items[k]} |`).join('\n')}\n`)
console.log(JSON.stringify({ ...out, samples: undefined }))
