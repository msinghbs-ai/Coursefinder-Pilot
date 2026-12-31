// Guards: CF-247 s1608 (Platform Admin 4 Dec 2026 16:46 (3), FI-20261204-019 (4)): fee-schedule-etl dry-runs and applies from a stored capture only when the site refuses the direct read; the capture must be taken from the schedule's own address and match its sha-256; the stored copy comes before any paid route; apply records the capture itself and stays per row
// CF-247 s1608. supabase/functions/fee-schedule-etl/, scripts/fee-schedule-run.mjs, supabase/migrations/20261213071000_cf247_s1608_fee_schedule_stored_capture.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'
import { transformSync } from 'esbuild'

const { markdownRows } = await import(pathToFileURL('supabase/functions/fee-schedule-etl/md-rows.ts').href)
const E = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const M = fs.readFileSync('supabase/migrations/20261213071000_cf247_s1608_fee_schedule_stored_capture.sql', 'utf8')
const S = fs.readFileSync('scripts/fee-schedule-run.mjs', 'utf8')
const W = fs.readFileSync('.github/workflows/fee-schedule-run.yml', 'utf8')

function parseRows() {
  // s2010: the shipped parser with its code-cell helpers, compiled from the source (types removed by esbuild)
  const src = E.slice(E.indexOf('const CODE_CELL'), E.indexOf('// s1602 (Platform Admin 4 Dec 10:51, item 3)')).replace(/export function/g, 'function')
  expect(src).toContain('function parseRows(rows: string[], rules: ReadRules)')
  const FEE_CELL = /^(?:A|AU)?\$\s?(\d{1,3}(?:,\d{3})+|\d{4,6})(?:\.00)?(?:\s*\/\s*(?:year|yr|annum))?$/i
  // PR-B B1: the amount cells, range and excluded titles are reader rules; the test passes today's values
  const rules = { cells: [FEE_CELL], range: [12000, 150000], exclude: [/english for academic|general english|elicos|english language/i] }
  const parse = new Function(transformSync(src, { loader: 'ts' }).code + '\nreturn parseRows')()
  return (rows) => parse(rows, rules)
}

// rows as the pilot's stored captures print them (QUT and Federation, 3 Dec 2026)
const MD = [
  '| Course | Code | CRICOS | Duration | Annual fee |',
  '|---|---|---|---|---|',
  '| Urban and regional planning | EB01 | 114081B | 5.5 years | $45,000 |',
  '|Master of Human Movement (Research)|PO9|041560F|l||$38,900|$19,450|180|78|1.5 years|',
  'Fees are indicative and may change.',
  '| **Bachelor of Nursing** | NS01 | 012345A | 3 years | $41,500 |',
].join('\n')

test('a Markdown capture is read as its table rows, in the PDF and HTML readers\' shape; the separator and prose are not rows', () => {
  const rows = markdownRows(MD)
  expect(rows).toEqual([
    'Course | Code | CRICOS | Duration | Annual fee',
    'Urban and regional planning | EB01 | 114081B | 5.5 years | $45,000',
    'Master of Human Movement (Research) | PO9 | 041560F | l | $38,900 | $19,450 | 180 | 78 | 1.5 years',
    'Bachelor of Nursing | NS01 | 012345A | 3 years | $41,500',
  ])
})

test('the existing parser reads those rows unchanged: the annual amount, the first amount after the code', () => {
  const out = parseRows()(markdownRows(MD))
  expect(out.rows.map((r) => [r.course_cricos, r.amount, r.title])).toEqual([
    ['114081B', 45000, 'Urban and regional planning'],
    ['041560F', 38900, 'Master of Human Movement (Research)'],
    ['012345A', 41500, 'Bachelor of Nursing'],
  ])
})

test('the legacy capture follows a direct refusal and the retained-only route checks the selected SHA before any use', () => {
  const at = (s) => E.indexOf(s)
  // s1801: the routes run in the order of reader rule fees.schedule_routes (seed: direct, stored_capture, firecrawl); a stored copy is used only when the
  // request names one, and only after a refused direct read when direct comes first (any other direct failure stops the run)
  const retained = 'if (!(registerSource || retainedOnly || t(body.storage_path))) continue;'
  expect(E).toContain('if (!refusedStatus(rr.status)) throw Error(`HTTP ${rr.status}`);')
  expect(at('if (rr.ok) { b = new Uint8Array')).toBeGreaterThan(-1)
  expect(at('if (rr.ok) { b = new Uint8Array')).toBeLessThan(at(retained))
  expect(at(retained)).toBeLessThan(at('svc_coverage_firecrawl'))
  expect(E).toContain('if (retainedOnly && want !== expectedSha) throw Error')
  expect(E).toContain('c.rpc("svc_fee_schedule_stored_capture_v1", { p_storage_path: t(body.storage_path), p_url: sc.url })')
  expect(E).toContain('if (want !== await hex(stored) && want !== await hex(b)) throw Error("stored capture differs from its recorded sha-256; nothing read")')
  expect(E).toContain('via = "stored_capture"')
  expect(E).toContain('pipeThrough(new DecompressionStream("gzip"))')
  expect(M).toContain("split_part(split_part(e.source_url, '#', 1), '?', 1) = split_part(split_part(btrim(p_url), '#', 1), '?', 1)")
  expect(M).toContain("coalesce(e.content_hash, '') ~ '^[0-9a-f]{64}$'")
  expect(M).toMatch(/revoke all on function public\.svc_fee_schedule_stored_capture_v1\(text, text\) from public, anon, authenticated;/)
})

test('apply records the capture itself as the evidence (no copy), keeps the per-code limit, and labels Markdown as Markdown', () => {
  expect(E).toContain('const path = capture ? capture.storage_path : `layer2/${sc.country ?? "AU"}/fee-schedules/')  // s2349: the country of the list's register
  expect(E).toContain('if (!capture) {')
  expect(E).toContain('p_sha256: capture ? capture.content_hash : sha')
  expect(E).toContain('if (parsed.rows.length < (only ? 1 : 10)) throw Error("too few rows parsed; apply refused")')
  expect(E).toContain('if (mode === "apply" && sc.held) throw Error')
  expect(M).toContain("<> '2cd66eea5f3f91479db16e60fcfee44e'")
  expect(M).toContain("when p_storage_path ~* '\\.md(\\.gz)?$' then 'text/markdown'")
})

test('the runner passes the capture only when given, refuses a path outside evidence storage, and prints what was read', () => {
  expect(W).toContain('storage_path:')
  expect(W).toContain('IN_STORAGE_PATH: ${{ inputs.storage_path }}')
  expect(S).toContain("...(storagePath ? { storage_path: storagePath } : {})")
  expect(S).toContain("!/^[A-Za-z0-9][A-Za-z0-9/_.-]{8,300}$/.test(storagePath)")
  expect(S).toContain('capture: res.capture,')
  expect(M).not.toMatch(/^\s*(drop|delete|truncate|alter table)\b/im)
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
})
