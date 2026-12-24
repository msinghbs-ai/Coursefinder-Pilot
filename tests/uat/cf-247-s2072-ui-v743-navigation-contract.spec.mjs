// Guards: UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42 AEDT, admin #3876; UNTETHER-01 release 50; contract admin #3897): the menu follows the
// v7.4.3 flow (Catalogue, Sources, Readers, Admission, Operations), every kept page keeps its key, slug and role floor, every address of the retired
// Layer 2/3 page opens the page its tab moved to, and no retired word ("Layer 2/3", "Layer 3", "Build & enrich", "Enrich fields", "Enrichment plan",
// "Adapter builder", "Build adapter") is drawn by a reachable screen. UI-V743-Wording (COORD-S1 release 148 item 3; UNTETHER-01 §8 exit criterion 5): no
// "Adapter" is drawn either, and the settings and job texts the server sends are drawn through shownWords.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'
import { MODULES, PAGES, SECTIONS, resolveTarget, allowedTabs, moduleSteps } from '../../src/nav-map.js'
import { needsAttention, splitStopped } from '../../src/health-exec.js'
import { shownWords } from '../../src/lib/shown-words.js'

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
const NOT_SCREENS = new Set(['src/release-manifest.js', 'src/release-history-legacy.js', 'src/release-history.js'])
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
  // UI-Untether-Cleanup (25 Dec 2026): the retired screens are gone, not only unmounted
  for (const f of ['EnrichFields', 'EnrichPlan', 'FeeReader', 'QueueWatch', 'GapCauses']) expect(fs.existsSync(`src/${f}.jsx`), f).toBe(false)
  expect(fs.readFileSync('src/mature-main.jsx', 'utf8')).not.toMatch(/<(EnrichFields|EnrichPlan|FeeReader|QueueWatch|DeliveryOperatorFolds)\b/)
  expect(fs.readFileSync('src/mature-main.jsx', 'utf8')).toContain('<Stats15m onError={onError}/>') // its snapshots still run
})

// COORD-S1 release 57 §3 (spec Amendment 2, D2): no pipeline "Enrich" is drawn on a screen or in a guide. Exactly three names stay, because
// they are names: the product tier "Enriched description" (its "Basic to Enriched upgrade" names the same tier), "Apollo contact enrichment"
// and "Licensed enrichment". A literal that is only an identifier (a slug, key or class) is not drawn; a server name drawn through shownWords
// is checked as shownWords draws it; a guide's quotation of the Platform Admin's own words is kept as said.
const ENRICH_NAMES = /enriched description|basic to enriched upgrade|apollo contact enrichment|licensed enrichment/gi
// Each word is read inside the literal (or JSX text) that holds it on its line, so no match runs across code.
// catalogue-columns.js is data: CatalogueColumns.jsx draws its group headings and column labels through shownWords (checked below)
const REWORDED_DATA = new Set(['src/catalogue-columns.js'])
const enclosing = (line, at) => {
  for (let i = at - 1; i >= 0; i--) {
    const q = line[i]
    if (q === '>' || q === '}') { const j = line.slice(at).search(/[<{]/); return j < 0 ? null : { jsx: true, t: line.slice(i + 1, at + j) } }
    if (q === "'" || q === '"' || q === '`') { const j = line.indexOf(q, at); return { jsx: false, t: j < 0 ? line.slice(i + 1) : line.slice(i + 1, j) } }
  }
  return null
}
test('no pipeline "Enrich" is drawn: only the three names in Amendment 2 remain', () => {
  const hits = []
  for (const f of walk('src').filter((f) => /\.(jsx?|tsx?)$/.test(f)).map((f) => f.split(path.sep).join('/'))) {
    if (NOT_SCREENS.has(f) || f === 'src/lib/shown-words.js') continue
    const src = fs.readFileSync(f, 'utf8'), rewords = REWORDED_DATA.has(f) || /import \{[^}]*\bshownWords\b[^}]*\} from/.test(src) // JSX text is drawn as written
    for (const raw of stripComments(src).split('\n')) {
      const line = f.startsWith('src/guide/') ? raw.replace(/"[^"]{1,400}"/g, '""') : raw // a guide's quotation of the Platform Admin is kept as said
      for (const m of line.matchAll(/(?<![\w-])[Ee]nrich(?:ment|ed|ing|es)?(?![\w-])/g)) {
        const e = enclosing(line, m.index), t = e?.t
        if (t == null || !/ /.test(t.trim()) || /;|=>| = |\w\.\w/.test(t)) continue // a slug, key, class or code: never drawn as words
        const drawn = (e.jsx || !rewords ? t : shownWords(t)).replace(ENRICH_NAMES, '')
        if (/(?<![\w-])[Ee]nrich(?:ment|ed|ing|es)?(?![\w-])/.test(drawn)) hits.push(`${f}: ${t.slice(0, 120)}`)
      }
    }
  }
  expect(hits).toEqual([])
  const cc = fs.readFileSync('src/CatalogueColumns.jsx', 'utf8')
  expect(cc).toContain('{shownWords(groupHeading(screen, g))}'); expect(cc).toContain('<span>{shownWords(c.label)}</span>')
})

// UI-V743-Wording (COORD-S1 release 148 item 3, UNTETHER-01 §8 exit criterion 5): "Adapter" is not drawn. Identifiers (adapter_state, data-adapter-*,
// AdaptersWorkspace) are not words on a screen; a literal drawn through shownWords is checked as shownWords draws it.
test('no "Adapter" is drawn by a reachable screen', () => {
  const hits = [], RX = /(?<![\w-])[Aa]dapters?(?![\w-])/
  for (const f of walk('src').filter((f) => /\.(jsx?|tsx?)$/.test(f)).map((f) => f.split(path.sep).join('/'))) {
    if (NOT_SCREENS.has(f) || f === 'src/lib/shown-words.js') continue
    const src = fs.readFileSync(f, 'utf8'), rewords = REWORDED_DATA.has(f) || /import ?\{[^}]*\bshownWords\b[^}]*\} ?from/.test(src)
    for (const line of stripComments(src).split('\n')) {
      for (const m of line.matchAll(/(?<![\w-])[Aa]dapters?(?![\w-])/g)) {
        const e = enclosing(line, m.index), t = e?.t
        if (t == null || !/ /.test(t.trim()) || /;|=>| = |\w\.\w/.test(t)) continue
        if (RX.test(e.jsx || !rewords ? t : shownWords(t))) hits.push(`${f}: ${t.slice(0, 120)}`)
      }
    }
  }
  expect(hits).toEqual([])
})

// Texts of the kinds the server sends for settings and scheduled jobs (labels, help, used-by lines, job descriptions), as read on 24 Dec 2026.
const SERVER_TEXTS = ['Adapter status', 'Layer 2/3 › Universities', 'Layer 3 AI validation', 'Enrichment coverage snapshot', 'Hourly snapshot of enrichment coverage.',
  'Every 15 minutes: gives each enrichment queue a state', 'Enrich items skipped because the course is locked', 'Target T4: futile enrichment items a day',
  'The enrichment category each lane belongs to', 'eligible for source-backed enrichment', 'universities waiting to admit or enrich every field']
test('settings and job texts from the server are drawn in today\'s words; the outside names and setting keys stay', () => {
  for (const t of SERVER_TEXTS) expect(shownWords(t), t).not.toMatch(/Layer 2\/3|Layer 3|(?<![\w.-])[Ee]nrich(?:ment)?(?![\w.-])|(?<![\w-])[Aa]dapters?(?![\w-])/)
  for (const t of ['Apollo contact enrichment', 'Licensed enrichment', 'Enriched description', 'enrich.focus_top_n']) expect(shownWords(t)).toBe(t)
  const draws = {
    'src/SettingsRegister.jsx': ['<strong>{shownWords(s.label)}</strong>', '<small>{shownWords(s.help)}</small>', "Used by: {shownWords(s.used_by||'—')}", 'label:shownWords(x.label)'],
    'src/Toolsets.jsx': ['<strong>{shownWords(s.label)}</strong>', '{shownWords(s.help)}'],
    'src/ui-v1/KeyControls.jsx': ['<strong>{shownWords(s.label)}</strong>', '{shownWords(s.help)}'],
    'src/LaneFunnels.jsx': ['{shownWords(s.label||s.key)}', "{shownWords(s.used_by||'—')}"],
    'src/EngineControl.jsx': ['<strong>{shownWords(x.label)}</strong>', '{shownWords(x.help)}'],
    'src/SettingsBackup.jsx': ['{shownWords(s.label||s.key)}', '{shownWords(s.section||s.toolset_key)}'],
    'src/ui-v1/AutomationsView.jsx': ['{shownWords(j.label||j.job)}', '{shownWords(d.label)}', '{shownWords(d.what)}', 'export const plainDescription=t=>shownWords('],
    'src/Progress.jsx': ['{shownWords(j.description)}', '{shownWords(x.what)}', '{shownWords(g.label)}'],
    'src/AutomationProgress.jsx': ['{shownWords(t.title)}', '{shownWords(a.label)}'],
  }
  for (const [f, list] of Object.entries(draws)) { const src = fs.readFileSync(f, 'utf8'); for (const d of list) expect(src, `${f} ${d}`).toContain(d) }
})

// UI-Untether-Cleanup (V743-PHASE-PLAN-PARALLEL.md §4; UNTETHER-01 §8 item 5): the Admin names the nine v7.4.3 modules and no other
test('the menu and page titles show the nine v7.4.3 modules, each one placed, and nothing else as a module', () => {
  const nine = ['UniScout', 'UniFinder', 'UniRead', 'UniAdmit', 'UniGovern', 'UniWrite', 'UniValidate', 'UniPublish', 'UniTrace']
  expect(MODULES.map((m) => m.key)).toEqual(nine)
  const placed = new Set()
  for (const p of Object.values(PAGES)) {
    if (p.module) expect(nine, p.key).toContain(p.module)
    if (p.modules) { expect(p.modules, p.key).toContain(p.module); expect(p.modules.every((m) => nine.includes(m)), p.key).toBe(true) }
    for (const m of moduleSteps(p)) placed.add(m.key)
  }
  expect([...placed].sort()).toEqual([...nine].sort())
  for (const k of [...SECTIONS.find((s) => s.label === 'Sources').pages, ...SECTIONS.find((s) => s.label === 'Readers').pages, ...SECTIONS.find((s) => s.label === 'Admission').pages]) expect(PAGES[k].module, k).toBeTruthy()
})

test('no "Layer 2" is drawn by a screen: the reading layer is UniScout, UniFinder and UniRead', () => {
  const hits = []
  for (const f of walk('src').filter((f) => /\.(jsx?|tsx?)$/.test(f)).map((f) => f.split(path.sep).join('/'))) {
    if (NOT_SCREENS.has(f) || f.startsWith('src/guide/') || f === 'src/lib/shown-words.js') continue
    if (/\bLayers? 2\b/.test(drawable(fs.readFileSync(f, 'utf8')))) hits.push(f)
  }
  expect(hits).toEqual([])
  expect(shownWords('Layer 2 to 4 work: stuck items and review backlog')).toBe('Reader and Layer 4 work: stuck items and review backlog')
})

// Mockup 6 ("Only live components"): the shape and times are the live read of 25 Dec 2026, 01:54 AEDT
test('Platform health: the checks and issues of switched-off jobs leave the front; a live check that goes quiet stays', () => {
  const now = '2026-12-24T14:54:00Z', old = '2026-12-02T23:34:00Z'
  const h = { counts: { critical: 1, warning: 2 },
    checks: [{ key: 'cron', status: 'warning', checked_at: now, cadence_minutes: 10 }, { key: 'edge_deployed', status: 'skipped', checked_at: '2026-12-24T02:39:00Z', cadence_minutes: 1440 },
      { key: 'queue_watch', status: 'skipped', checked_at: old, cadence_minutes: 15 }, { key: 'budgets', status: 'warning', checked_at: old, cadence_minutes: 10 }],
    issues: [{ check_key: 'queue_watch:fid_det', severity: 'warning', title: 'Deterministic fee, intake and deadline reader: failing', last_seen: old }, { check_key: 'budgets:floor', severity: 'warning', title: 'Low', last_seen: old },
      { check_key: 'cron:failed:x', severity: 'critical', title: 'x', last_seen: now }] }
  const s = splitStopped(h)
  expect(s.checks.map((c) => c.key)).toEqual(['queue_watch'])
  expect(s.issues.map((i) => i.check_key)).toEqual(['queue_watch:fid_det'])
  expect(s.live.checks.map((c) => c.key)).toEqual(['cron', 'edge_deployed', 'budgets']) // budgets went quiet but was not switched off
  expect(s.live.counts).toEqual({ critical: 1, warning: 1 })
  expect(needsAttention(s.live).some((x) => /Deterministic/.test(x.title))).toBe(false)
  expect(splitStopped({ checks: [], issues: h.issues }).live.issues).toHaveLength(3) // nothing to compare with: nothing is hidden
})
