// Guards: overnight build Track W F6: a fee row's own year note overrides the page or document heading year in the fee page reader; worker v1.0.89
// CF-247 S1549. supabase/functions/coverage-sweep/fees.ts and index.ts
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const FEES = fs.readFileSync('supabase/functions/coverage-sweep/fees.ts', 'utf8')
const IX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')

test('the reader takes the row year from the row note, which overrides the heading year', () => {
  expect(FEES).toContain(`- fee_year: the year the row's own words give. A note on the row itself (for example "*2026 fees" or "2026 fee; 2027 fees are TBA") overrides the year of the page or document heading;`)
  expect(FEES).toContain("never move a row to the heading's year when its own note names another year.")
})

test('the worker version moves to v1.0.89 and the prompt file is regenerated from the source', () => {
  expect(IX).toContain('const WORKER = "coverage-sweep-worker-v1.0.89";')
  const P = JSON.parse(fs.readFileSync('docs/platform/ai-prompts.json', 'utf8'))
  expect(P.worker).toMatch(/^coverage-sweep-worker-v1\.0\.(89|9[0-9])$/)  // s1569: the newest bump pins the exact version
  expect(JSON.stringify(P)).toContain('overrides the year of the page or document heading')
})
