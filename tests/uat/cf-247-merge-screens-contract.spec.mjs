// Guards: CF-247 merge screens: Screen review package 3 (v2.15.123): duplicate screens merged;
// Screen review package 3 (v2.15.123): duplicate screens merged; nothing a person used is lost.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { PAGES, SECTIONS, resolveTarget } from '../../src/nav-map.js'

const read = p => fs.readFileSync(p, 'utf8')

test('Regulatory settings merged into Layer 1; its Pilot reset and the readiness gates sit on the Go-live checklist', () => {
  expect(PAGES.regulatory).toBeUndefined()
  expect(SECTIONS.find(s => s.label === 'Platform settings').pages).toEqual(['environment', 'services', 'migration']) // v2.15.301: Data model retired; Storage & retention is a Platform health tab; v2.15.300: Scrapers & fetchers is Models & services › Fetchers
  expect(PAGES.migration.label).toBe('Go-live checklist')
  expect(PAGES.environment.label).toBe('Settings') // v2.15.160: the pipeline settings page, keys below
  // v2.15.246 (bugs 11/10-3): Manual batch runs retired; each source has Run now in Layer 1 › Sources, recorded as one job.
  expect(PAGES.layer1.tabs).toBeUndefined() // v2.15.301: one Sources page
  expect(resolveTarget('regulatory-settings').unknown).toBe(true)  // v7.2 PR-D D4 (9 Dec 2026): the old address is retired
  expect(resolveTarget('layer-1-register', new URLSearchParams({ tab: 'batch' }))).toMatchObject({ page: 'layer1', tab: '' })
  const main = read('src/mature-main.jsx')
  expect(main).not.toContain('mode="batch"')
  // v2.15.228: Reset database retired (Platform Admin, 9 Oct 2026)
  expect(main).not.toContain('mode="reset"')
  expect(read('src/lib/supabase.js')).not.toContain('pilot-reset')
  expect(fs.existsSync('src/RegulatorySettings.jsx')).toBe(false) // 18 Oct 2026: unused screen retired
})

test('Readiness is flat: Capacity, gates and UAT on Go-live (v2.15.301); Layer 4 › Blocks retired (v2.15.253)', () => {
  expect(PAGES.health.tabs.map(t => t.key)).toEqual(['checks', 'queues', 'integration', 'storage', 'completeness']) /* v2.16.24 Wave 2: Country & category completeness */ // CF-247 2 Nov 2026: Integration queue (PIM Admin and above); v2.15.319: Work queues (progress watchdog); v2.15.301: Capacity moved to the Go-live checklist; Storage & retention here
  expect(resolveTarget('platform-health', new URLSearchParams({ tab: 'readiness' }))).toMatchObject({ page: 'migration', tab: '' })
  expect(read('src/mature-main.jsx')).toContain('<section data-golive-capacity><PlatformMaturity rank={rank} onError={onError} view="capacity"/></section>')
  expect(PAGES.layer4.tabs.find(t => t.key === 'blocks')).toBeUndefined()
  const main = read('src/mature-main.jsx')
  // v2.15.300: the Inbox; UI-V743-Navigation: Flags (moved from Layer 2/3) is the second tab, and every other tab opens the Inbox
  expect(main).toContain("case'layer4':return tab==='holds'?<FlagsPanel onError={onError}/>:<Layer4Inbox onError={err} routeParams={routeParams}/>")
  expect(main).not.toContain('view="blocks"')
  const pm = read('src/platform-maturity-entry.jsx')
  expect(pm).toContain("view==='capacity'?<>")
  expect(pm).toContain("view==='golive'?<>")
  expect(pm).not.toContain('BlockConsole')
})

test('v2.15.124: Readiness by area is part of Attributes; the cross-layer Sources list is under Operations', () => {
  expect(PAGES.coverage.tabs).toBeUndefined() // UI-CoverageCompletenessSimplification (20 Dec 2026): Course coverage only; before: ['courses', 'attributes'] /* SS-020 step 4: Progress is on Layer 2/3 › Operations */ // v2.15.301: Flags is Layer 2/3 › Flags // v2.15.300: Counsellor reports in the Inbox /* v2.15.282: Flags; v2.15.292: Counsellor reports */ // v2.15.266: Progress; v2.15.200 Decision 254: Universities retired into Layer 2 › Adapters
  expect(resolveTarget('coverage', new URLSearchParams({ tab: 'domains' })).tab).toBe('') // UI-CoverageCompletenessSimplification: Readiness by area retired; the old tab opens Course coverage
  expect(resolveTarget('data-quality-readiness').unknown).toBe(true)  // v7.2 PR-D D4 (9 Dec 2026): the old address is retired
  expect(PAGES.layer1.tabs).toBeUndefined() // v2.15.301: one Sources page with a layer filter (registers first); v2.15.246: one Sources list
  expect(SECTIONS.find(s => s.label === 'Operations').pages).toEqual(['health', 'jobs']) // v2.15.301: Sources is Layer 1, API usage is a Settings tab; UI-V743-Navigation: Evidence is Sources › University pages & captures
  expect(SECTIONS.find(s => s.label === 'Sources').pages).toContain('evidence')
  expect(resolveTarget('layer-1-register', new URLSearchParams({ tab: 'sources' })).page).toBe('layer1')
  expect(resolveTarget('pipeline-sources').unknown).toBe(true)  // v7.2 PR-D D4 (9 Dec 2026): the old address is retired
  expect(fs.existsSync('src/data-quality-entry.jsx')).toBe(false) // UI-CoverageCompletenessSimplification: Readiness by area retired
})

test('v2.15.124: Schedules folded into Automations; the copied job list is gone (history is on Jobs)', () => {
  expect(PAGES.jobs.tabs.map(t => t.key)).toEqual(['automations', 'jobs', 'tasks']) // v2.15.197: Task manager; v2.15.300: Priority queue retired
  // SS-020 follow-up (Decision 269 amendment, 4 Nov 2026): the refresh schedules left Automations; their old addresses open Layer 1 › Sources
  expect(resolveTarget('scheduled-jobs', new URLSearchParams({ tab: 'schedules' })).page).toBe('layer1')
  expect(resolveTarget('scheduled-tasks').unknown).toBe(true)  // v7.2 PR-D D4 (9 Dec 2026): the old address is retired
  expect(fs.existsSync('src/ScheduledJobsWorkspace.jsx')).toBe(false)
})
