// Guards: CF-247 s1626 (PA-046, Platform Admin D48, 5 Dec 2026; COORD-20261205-030 (7)): the six temporary functions of 3 Dec 2026 are on the fixed retired list with their recorded decision, have no source in the repository and are not deployable, so the Deploy edge functions workflow can delete them
// CF-247 s1626. .github/workflows/deploy-edge-functions.yml
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const W = fs.readFileSync('.github/workflows/deploy-edge-functions.yml', 'utf8')
const ALLOW = fs.readFileSync('.github/edge-functions.json', 'utf8')
const SIX = ['tmp-au5-capture-20261203', 'tmp-au5-report-20261203', 'tmp-mapping-trial-20261203', 'tmp-desc-sections-20261203', 'tmp-aer-pilot-20261203', 'tmp-aer-subpage-probe-20261203']

test('the six temporary functions are on the retired list, with no source and not deployable', () => {
  const retired = W.match(/RETIRED="([^"]*)"/)[1].split(/\s+/).filter(Boolean)
  for (const f of SIX) {
    expect(retired, f).toContain(f)
    expect(fs.existsSync(`supabase/functions/${f}`), f).toBe(false)
    expect(ALLOW, f).not.toContain(`"${f}"`)
  }
})

test('the retirement names its decision and the archive of the live source', () => {
  expect(W).toContain('CF-247 s1626 (PA-046, Platform Admin D48, 5 Dec 2026 07:42 AEDT; COORD-20261205-030 (7))')
  expect(W).toContain('docs/archive/tmp-functions-20261203, commit 7e024c1')
})
