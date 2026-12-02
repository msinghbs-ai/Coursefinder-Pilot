// Guards: CF-247 s1488 (Platform Admin prompt 2 Dec 2026 20:13 AEDT, reason 1 "dropped printed requirements"): the hand-started run of the worker's read-only mode aer_quote_classify across every refused course read only reads (no writer call, no model, no fetch), is bounded (page size 1 to 60, at most 200 calls) and keyset-paged, and reports counts per dropped quote and per distinct read
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('scripts/aer-quote-classify.mjs', 'utf8')
const w = fs.readFileSync('.github/workflows/aer-quote-classify.yml', 'utf8')

test('reads only: the one worker call is the read-only mode; no writer call', () => {
  expect(s).toContain("import { need, worker, summary } from './boost-live-lib.mjs'")
  expect(s).toContain("const res = await worker(`jsonb_build_object('mode', 'aer_quote_classify', 'limit', ${size}, 'after', ${after})`)")
  expect(s).not.toMatch(/\bop\(|openrouter|firecrawl|insert into|update |delete from/i)
})

test('bounded and keyset-paged; counts per quote and per distinct read', () => {
  expect(s).toContain('const size = Math.min(Math.max(Number(process.argv[2]) || 40, 1), 60)')
  expect(s).toContain('const maxPages = Math.min(Math.max(Number(process.argv[3]) || 40, 1), 200)')
  expect(s).toContain('if (!res.next_after || res.items < size) break')
  expect(s).toContain('| Class | Dropped quotes | Distinct reads |')
  expect(w).toContain('workflow_dispatch:')
  expect(w).not.toMatch(/^\s+(schedule|push|pull_request):/m)
  expect(w).toContain('run: node scripts/aer-quote-classify.mjs "$IN_SIZE" "$IN_PAGES"')
})
