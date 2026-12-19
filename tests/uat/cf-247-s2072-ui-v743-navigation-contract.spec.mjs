// Guards: UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42 AEDT, admin #3876; UNTETHER-01 release 50; contract admin #3897): the menu follows the
// v7.4.3 flow (Catalogue, Sources, Readers, Admission, Operations), every kept page keeps its key, slug and role floor, every address of the retired
// Layer 2/3 page opens the page its tab moved to, and no retired word ("Layer 2/3", "Layer 3", "Build & enrich", "Enrich fields", "Enrichment plan",
// "Adapter builder", "Build adapter") is drawn by a reachable screen.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'
import { PAGES, SECTIONS, resolveTarget, allowedTabs } from '../../src/nav-map.js'

const go = (t, q = '') => { const r = resolveTarget(t, new URLSearchParams(q)); return r.page + (r.tab ? '?tab=' + r.tab : '') }

test('the menu groups and their pages (contract §1)', () => {
  const groups = Object.fromEntries(SECTIONS.filter((s) => s.label).map((s) => [s.label, s.pages]))
  expect(SECTIONS.map((s) => s.label)).toEqual(['', 'Catalogue', 'Sources', 'Readers', 'Admission', 'Operations', 'Platform settings', 'Administration', 'Guides'])
  expect(groups.Catalogue).toEqual(['courses', 'providers', 'contacts', 'scholarships', 'entry', 'rankings', 'destination', 'reference'])
  expect(groups.Sources).toEqual(['layer1', 'evidence'])
  expect(groups.Readers).toEqual(['readers'])
  expect(groups.Admission).toEqual(['layer4', 'delivery', 'coverage', 'governance'])
  expect(groups.Operations).toEqual(['health', 'jobs'])
  expect(Object.keys(PAGES)).not.toContain('layer2')
})

test('labels, slugs and role floors (contract §1)', () => {
  const pg = (k) => PAGES[k]
  expect([pg('layer1').label, pg('layer1').slug, pg('layer1').min]).toEqual(['Registers', 'layer-1-register', 3])
  expect([pg('evidence').label, pg('evidence').slug]).toEqual(['University pages & captures', 'evidence'])
  expect(pg('evidence').tabs.map((t) => [t.key, t.label, t.min])).toEqual([['copies', 'Saved copies', 3], ['pages', 'Course pages', 3]])
  expect([pg('readers').label, pg('readers').slug]).toEqual(['Reader workbench', 'reader-workbench'])
  expect(pg('readers').tabs.map((t) => [t.key, t.min])).toEqual([['workbench', 5], ['universities', 3], ['maintenance', 4]])
  expect([pg('delivery').label, pg('delivery').slug, pg('delivery').min]).toEqual(['Data delivery', 'data-delivery', 3])
  expect(pg('layer4').tabs.map((t) => t.key)).toEqual(['inbox', 'holds'])
  expect(pg('layer4').tabs.find((t) => t.key === 'holds').min).toBe(3)
  expect(pg('scholarships').tabs.map((t) => t.key)).toEqual(['list', 'coverage', 'reading'])
  expect(pg('scholarships').tabs.find((t) => t.key === 'reading').min).toBe(4)
  for (const k of ['layer4', 'coverage', 'governance', 'health', 'jobs']) expect(pg(k), k).toBeTruthy()
  // the workbench stays a rank-5 tab; rank 4 sees the other two
  expect(allowedTabs(pg('readers'), 4).map((t) => t.key)).toEqual(['universities', 'maintenance'])
})

test('every address of the retired Layer 2/3 page opens the page its tab moved to (contract §2)', () => {
  for (const root of ['layer-2-discovery', 'layer2', 'layer-2-3-build-enrich']) {
    expect(go(root)).toBe('delivery')
    expect(go(root, 'tab=operations')).toBe('delivery')
    for (const t of ['universities', 'adapters', 'onboarding', 'start', 'history', 'profiles']) expect(go(root, `tab=${t}`), `${root} ${t}`).toBe('readers?tab=universities')
    for (const t of ['builder', 'enrich', 'plan']) expect(go(root, `tab=${t}`), `${root} ${t}`).toBe('readers?tab=workbench')
    expect(go(root, 'tab=maintenance')).toBe('readers?tab=maintenance')
    expect(go(root, 'tab=sources')).toBe('evidence?tab=pages')
    expect(go(root, 'tab=flags')).toBe('layer4?tab=holds')
    expect(go(root, 'tab=scholarships')).toBe('scholarships?tab=reading')
  }
  expect(go('adapter-builder')).toBe('readers?tab=workbench')
  expect(go('enrich-fields')).toBe('readers?tab=workbench')
  expect(go('enrichment-plan')).toBe('readers?tab=workbench')
  expect(go('course-sources')).toBe('evidence?tab=pages')
  expect(go('coverage', 'tab=flags')).toBe('layer4?tab=holds')
  const b = resolveTarget('layer-2-discovery', new URLSearchParams('tab=build&provider=p1'))
  expect([b.page, b.tab, b.params.get('build')]).toEqual(['readers', 'universities', 'p1'])
})

// Strings and JSX text outside comments, in every screen file that is still reachable.
const RETIRED_WORDS = ['Layer 2/3', 'Layer 3', 'Build & enrich', 'Build &amp; enrich', 'Enrich fields', 'Enrichment plan', 'Adapter builder', 'Build adapter']
// EnrichFields.jsx is scanned: its controls are reachable again as Data delivery folds (COORD-S1 release 53); EnrichPlan.jsx is not mounted
const NOT_SCREENS = new Set(['src/release-manifest.js', 'src/release-history-legacy.js', 'src/release-history.js', 'src/EnrichPlan.jsx'])
const stripComments = (s) => s.replace(/\{\/\*[\s\S]*?\*\/\}/g, '').replace(/\/\*[\s\S]*?\*\//g, '').replace(/(^|[^:'"`\\])\/\/[^\n]*/g, '$1')
// What a screen can draw: string literals (not object keys, which are data keys) and JSX text. Regex literals and comments are never drawn.
const drawable = (src) => {
  const s = stripComments(src); const out = []
  for (const m of s.matchAll(/'(?:[^'\\\n]|\\.)*'|"(?:[^"\\\n]|\\.)*"|`(?:[^`\\]|\\.)*`/g)) if (!/^\s*:/.test(s.slice(m.index + m[0].length, m.index + m[0].length + 3))) out.push(m[0])
  for (const m of s.matchAll(/[>}]([^<>{}]+)[<{]/g)) out.push(m[1])
  return out.join('\n')
}
const walk = (d) => fs.readdirSync(d, { withFileTypes: true }).flatMap((e) => e.isDirectory() ? walk(path.join(d, e.name)) : [path.join(d, e.name)])

test('no retired word is drawn by a reachable screen', () => {
  const hits = []
  for (const f of walk('src').filter((f) => /\.(jsx?|tsx?)$/.test(f)).map((f) => f.split(path.sep).join('/'))) {
    // shown-words.js is the table that rewords server names on screen; its patterns are what is replaced, not what is drawn
    if (NOT_SCREENS.has(f) || f.startsWith('src/guide/') || f === 'src/lib/shown-words.js') continue
    const text = drawable(fs.readFileSync(f, 'utf8'))
    for (const w of RETIRED_WORDS) if (text.includes(w)) hits.push(`${f}: ${w}`)
  }
  expect(hits).toEqual([])
  // the retired screens are not mounted from the menu
  const main = fs.readFileSync('src/mature-main.jsx', 'utf8')
  expect(main).not.toMatch(/<EnrichFields\b/); expect(main).not.toMatch(/<EnrichPlan\b/)
})
