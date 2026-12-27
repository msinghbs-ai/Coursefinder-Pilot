// Guards: CF-247 release 277 §3 and s2220. A mixed read must account for a bound course whose receipt is missing as well as the course read without a value.
// Offline proof contract. S1 supplies and runs the rolled-back fixture. No database access here.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

// A count from reader_job_item_results alone cannot see an item with no result.
// Require the missing receipt and both course outcomes in the same exercise.
// Accept a follow-up proof without changing the historical s2220 file.
function mixedProof(source) {
  if (!/mdg_cycle_admit_/i.test(source)) return false
  const code = source.replace(/\/\*[\s\S]*?\*\/|--[^\n]*/g, ' ')
  for (const [, , block] of code.matchAll(/\bdo\s+(\$\w*\$)([\s\S]*?)\1\s*;/gi)) {
    if (!/\bpipeline\.reader_job_items\b/i.test(block) || !/'missing'/i.test(block)) continue
    if (!/\bsecurity\.mdg_cycle_admit_(?:empty_)?v1\s*\(/i.test(block)) continue
    // Only assertions that can fail count. Ignore notices, fixture literals and success summaries.
    const assertions = [...block.matchAll(/\bif\s+([^;]*?)\bthen\s+raise\s+exception\b/gi)]
      .map(match => match[1]).join('\n')
    if (!/\boutcomes\b/i.test(assertions) || !/\bcourse_id\b/i.test(assertions)) continue
    if (!/\bcounts\b/i.test(assertions)) continue
    if (!/held:(?:read_)?missing\b/i.test(assertions)) continue
    if (!/held:(?:no_match|not_international_view|no_page_year|no_fee_reading|no_intake_reading)\b/i.test(assertions)) continue
    return true
  }
  return false
}

test('empty admit proof checks the missing course and its no-value sibling by course and reason', () => {
  const dir = 'supabase/tests'
  const proofs = fs.readdirSync(dir).filter(name => /^s\d+.*\.sql$/.test(name) && Number(name.match(/^s(\d+)/)[1]) >= 2220)
    .filter(name => mixedProof(fs.readFileSync(dir + '/' + name, 'utf8')))
  expect(proofs, 'Plant a missing receipt and a successful no-value read in one job. Assert both course IDs, distinct held reasons and their counts.').not.toHaveLength(0)
})
