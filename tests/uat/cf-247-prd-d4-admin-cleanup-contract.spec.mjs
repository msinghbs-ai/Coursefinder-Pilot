// Guards: v7.2 PR-D D4 (Platform Admin 9 Dec 2026 17:45, PR-D approved by name): the Admin clean-up stays done: the 16 screen parts the component register listed as retiring and past their date are gone and recorded as retired; no screen starts reader or adapter work (Adapter builder, Enrichment plan, the matrix source re-read); the old redirected addresses are retired from resolveTarget, keeping only those the screens still use
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { LEGACY, RETIRED_ADDRESSES, resolveTarget } from '../../src/nav-map.js'

const read = (p) => fs.readFileSync(p, 'utf8')
const M = read('supabase/migrations/20261214040500_cf247_prd_d4_retired_screen_parts.sql')

test('old addresses: only those still used redirect; every retired one opens the Dashboard and none comes back', () => {
  // UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): the retired Layer 2/3 page's own addresses are kept as redirects (each opens the page its tab moved to; s2072)
  expect(Object.keys(LEGACY).sort()).toEqual(['adapter-builder', 'administration', 'compare', 'course-sources', 'enrich-fields', 'enrichment-plan', 'jobs', 'layer-1-regulatory', 'layer-2-3-build-enrich', 'layer-2-discovery', 'layer-4-human-resolution', 'layer2', 'settings'])
  expect(RETIRED_ADDRESSES.length).toBeGreaterThanOrEqual(33)
  for (const a of RETIRED_ADDRESSES) {
    expect(LEGACY[a], a).toBeUndefined()
    if (!['provider-contacts', 'statistics-rankings'].includes(a)) expect(resolveTarget(a), a).toMatchObject({ page: 'dashboard', unknown: true })  // those two are page addresses in their own right
  }
  // still used: an old label the screens navigate by, the Administration sections and the Layer 1 settings switch
  expect(resolveTarget('Compare')).toMatchObject({ page: 'rankings', tab: 'compare' })
  expect(resolveTarget('Jobs')).toMatchObject({ page: 'jobs', tab: 'jobs' })
  expect(resolveTarget('Layer 4 — Human Resolution').page).toBe('layer4')
  expect(resolveTarget('administration', new URLSearchParams('section=layer1-sources')).page).toBe('layer1')
  expect(read('src/nav-map.js')).not.toContain('legacyL3')
})

test('no screen starts reader or adapter work: the Adapter builder, the Enrichment plan and the matrix source re-read', () => {
  const ab = read('src/AdapterBuilderTab.jsx')
  for (const s of ["p_action:'start'", "p_action:'propose'", "p_action:'add_sample'", "admin_uni_adapter_write',{p_action:'save'", "admin_uni_adapter_control',{p_action:'admit'", '<AdapterEditor ', '<AdapterReview ', 'data-builder-step="4"']) expect(ab, s).not.toContain(s)
  for (const k of ['capture', 'propose', 'save', 'admit']) expect(ab).toContain(`data-builder-retired="${k}"`)
  expect(read('src/mature-main.jsx')).not.toContain('data="builder-step0"')
  const ep = read('src/EnrichPlan.jsx')
  for (const s of ["call('run',", "call('retry',", "'Switch automatic on'", 'data-plan-runnow', 'data-plan-retry']) expect(ep, s).not.toContain(s)
  expect(ep).toContain("call('control',{auto:false,")  // switching automatic plans off stays
  expect(ep).toContain("call('cancel',{run_id:id")  // cancelling a run stays
  const aer = read('src/AerWorkspace.jsx')
  expect(aer).not.toContain("aer('reread'")
  expect(aer).not.toContain('testid="aer-reread"')
  expect(aer).toContain('data-aer-reread-engine')
})

test('the retiring screen parts: the leftovers are gone, and the register records the 16 parts as retired', () => {
  expect(fs.existsSync('src/ProviderDescriptionRunValidate.jsx')).toBe(false)
  expect(read('src/Toolsets.jsx')).not.toMatch(/const SECTION_ORDER=\[[^\]]*'(Search pass|Sample runs)'/)
  expect(M).toContain("set status = 'retired',")
  expect(M).toContain("where r.kind = 'screen' and r.status = 'retiring' and r.retire_after < date '2026-12-09'")
  expect((M.match(/^\s+'[^']+'(,|\);)$/gm) || []).length).toBe(16)
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: 16 screen parts/m)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
