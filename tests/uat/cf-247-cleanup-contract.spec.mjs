// Guards: CF-247 clean-up of the old system (Platform Admin, 9 Oct 2026).
// CF-247 clean-up of the old system (Platform Admin, 9 Oct 2026). Each batch removes only what is switched off or unused.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { readFileSync as __rf } from 'node:fs'
const EDGE_LIST = Object.entries(JSON.parse(__rf('.github/edge-functions.json', 'utf8')).functions).map(([k, v]) => `\n[${k}]=${v}`).join('') // CF-247 Phase 3: the allow-list moved to .github/edge-functions.json

const batch1 = ['cf212-qs-endpoint-verify', 'cf212-qs-evidence-upload', 'cf212-qs-page-probe', 'cf213-qs-meta-probe', 'cf231-qs2026-revalidate-once',
  'cricos-depth-inspect', 'layer1-au-full-gate', 'layer1-depth-uat', 'layer1-nz-gate-uat', 'layer1-nz-source-inspect', 'layer1-runtime-uat',
  'layer2-course-discover', 'layer2-trial-control', 'layer3-benchmark-go5', 'layer4-course-resolve', 'ranking-qs-2027-binary-recovery',
  'ranking-qs-2027-publish-recovery', 'ranking-qs-backfill-once', 'ranking-qs-backfill-trigger-once', 'ranking-qs-source-recovery',
  'ranking-qs-static-backfill-year', 'ranking-qs-upload-recovery', 'scholarship-course-fill-control', 'search-vector-gate']

test('batch 1: retired functions have no source, are on the retired list and are not deployable', () => {
  const wf = (fs.readFileSync('.github/workflows/deploy-edge-functions.yml', 'utf8') + EDGE_LIST)
  const retired = wf.match(/RETIRED="([^"]*)"/)[1].split(/\s+/).filter(Boolean)
  for (const f of batch1) {
    expect(fs.existsSync(`supabase/functions/${f}`), f).toBe(false)
    expect(retired, f).toContain(f)
    expect(wf, f).not.toContain(`[${f}]=`)
  }
})

test('batch 1: old cron jobs removed only while switched off; functions and history kept', () => {
  const m = fs.readFileSync('supabase/migrations-archive/20261008005200_cf247_cleanup_batch1_old_cron_jobs.sql', 'utf8')
  expect(m).toContain("if exists (select 1 from cron.job where jobname = j and active) then")
  expect(m).toContain('perform cron.unschedule(j);')
  expect(m).not.toMatch(/delete\s+from|drop\s+(table|function|schema)|truncate/i)
  for (const j of ['coursefinder-layer2-fanout-scheduler', 'coursefinder-layer2-qualification-finalizer', 'coursefinder-layer2-qualification-scheduler',
    'coursefinder-layer2-refresh-dispatcher', 'coursefinder-layer2-wave-scheduler', 'layer2-auto-discovery', 'layer2-stale-wave-closer', 'layer3-tuition-enqueue'])
    expect(m, j).toContain(`'${j}'`)
})

// Batch 2 (Platform Admin, 9 Oct 2026): the old data-admission system's screens, functions and leftovers.
const batch2 = ['layer2-extract', 'layer2-course-fact-extract', 'layer3-interpret', 'layer2-v2-diagnostic', 'layer2-sync-control',
  'layer2-config-control', 'layer2-acquire', 'layer2-batch-runner', 'layer2-scholarship-extract-v2', 'scholarship-scope-job-execute',
  'scholarship-runtime-control']
const batch2Ui = ['src/layer2-platform-entry.jsx', 'src/layer2-platform.css', 'src/Layer2AutomationSettings.jsx', 'src/Layer2DispatcherTuning.jsx',
  'src/layer2-dispatcher-tuning.css', 'src/scheduler-workflow-builder-entry.jsx', 'src/scheduler-workflow-builder.css',
  'src/layer2-provider-onboarding.jsx', 'src/ScholarshipRuntimeWorkspace.jsx', 'src/scholarship-runtime.css']
const srcFiles = dir => fs.readdirSync(dir, { withFileTypes: true }).flatMap(e => e.isDirectory() ? srcFiles(`${dir}/${e.name}`) : [`${dir}/${e.name}`])

test('batch 2: retired functions have no source, are on the retired list and are not deployable', () => {
  const wf = (fs.readFileSync('.github/workflows/deploy-edge-functions.yml', 'utf8') + EDGE_LIST)
  const retired = wf.match(/RETIRED="([^"]*)"/)[1].split(/\s+/).filter(Boolean)
  for (const f of batch2) {
    expect(fs.existsSync(`supabase/functions/${f}`), f).toBe(false)
    expect(retired, f).toContain(f)
    expect(wf, f).not.toContain(`[${f}]=`)
  }
})

test('batch 2: removed screens are gone and nothing in src/ or the edge functions still calls them', () => {
  for (const f of batch2Ui) expect(fs.existsSync(f), f).toBe(false)
  expect(fs.existsSync('20260926160000_layer2_stale_wave_closer.sql')).toBe(false)
  expect(fs.readFileSync('index.html', 'utf8')).not.toContain('scheduler-workflow-builder')
  const names = new RegExp(`(^|[^a-z0-9-])(${batch2.join('|')})([^a-z0-9-]|$)`)
  for (const f of [...srcFiles('src'), ...srcFiles('supabase/functions')].filter(f => /\.(jsx?|tsx?|css)$/.test(f))) {
    const s = fs.readFileSync(f, 'utf8')
    expect(s, f).not.toMatch(names)
    expect(s, f).not.toContain('current_layer2_wave')
    expect(s, f).not.toContain('layer3_source_pattern_queue')
    for (const ui of batch2Ui) expect(s, f).not.toContain(`./${ui.slice(4).replace(/\.(jsx|css)$/, '')}`)
  }
})

test('batch 2: Providers › Onboarding links each university to the Adapter builder; the provider registry stays (Refresh schedules retired 4 Nov 2026, SS-020 follow-up, s274)', () => {
  const main = fs.readFileSync('src/mature-main.jsx', 'utf8')
  // v2.15.253: the notice became the automatic onboarding list; each university opens in the Adapter builder
  // v2.15.300: the Onboarding list retired; each university row on Layer 2/3 › Universities opens the Adapter builder
  expect(fs.readFileSync('src/AdaptersWorkspace.jsx', 'utf8')).toContain("href={hrefFor('layer2','builder',{provider:pid})} data-uni-builder")
  expect(main).toContain("const Layer2ProviderConfig=lazyPage(()=>import('./layer2-provider-entry'),'Console')")
  expect(fs.readFileSync('src/layer2-provider-entry.jsx', 'utf8')).toContain("functions.invoke('layer2-provider-control'")
  const nav = fs.readFileSync('src/nav-map.js', 'utf8')
  expect(nav).toContain("{ key: 'workbench', label: 'Reader workbench', min: 5 },") // v2.15.318: back in the tabs (manual mode); UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): Reader workbench, same floor
})

test('batch 4: old database functions dropped behind md5 guards; tables and history kept; four dormant functions retired', () => {
  const m = fs.readFileSync('supabase/migrations-archive/20261008005600_cf247_cleanup_batch4_old_database.sql', 'utf8')
  expect((m.match(/^drop function /gim) || []).length).toBe(15)
  expect(m).not.toMatch(/^drop function [^;]*\bcascade\b/im)
  expect(m).not.toMatch(/drop\s+(table|schema|view)|truncate/i)
  expect(m).toContain("6e6f2d16653913617191a1520f26143f")
  const wf = (fs.readFileSync('.github/workflows/deploy-edge-functions.yml', 'utf8') + EDGE_LIST)
  const retired = wf.match(/RETIRED="([^"]*)"/)[1].split(/\s+/).filter(Boolean)
  for (const f of ['layer2-extract-v2', 'layer2-course-fact-extract-v2', 'layer2-scholarship-extract', 'layer2-scholarship-catalogue-enumerate']) {
    expect(fs.existsSync(`supabase/functions/${f}`), f).toBe(false)
    expect(retired, f).toContain(f)
    expect(wf, f).not.toContain(`[${f}]=`)
  }
  // batch 6 (9 Oct 2026) retired the provider-asset and old acquisition functions too
  for (const f of ['layer2-provider-page-fanout', 'layer2-provider-asset-promote', 'layer2-hotcourses-directory-parse', 'layer2-acquire-v2', 'layer2-scope-discover-scheduled']) {
    expect(fs.existsSync(`supabase/functions/${f}`), f).toBe(false)
    expect(retired, f).toContain(f)
    expect(wf, f).not.toContain(`[${f}]=`)
  }
})

test('batch 5: old scheduler-workflow, scope and scholarship-runtime chains dropped; admin_read dead branches removed', () => {
  const m = fs.readFileSync('supabase/migrations-archive/20261008005900_cf247_cleanup_batch5_old_database.sql', 'utf8')
  expect((m.match(/^drop function /gim) || []).length).toBe(31)
  expect(m).not.toMatch(/^drop function [^;]*\bcascade\b/im)
  expect(m).not.toMatch(/drop\s+(table|schema|view)|truncate|delete\s+from/i)
  expect(m).toContain("md5(replace(pg_get_functiondef(v_oid), E'\\r', ''))")
  expect(m).toContain("4949564e124715c4b0aabc1a39ccaafb")
  for (const keep of ['platform_health', 'jobs_runtime', 'layer2_acquisition_providers', 'layer3_queue_status', 'course_detail', 'scholarship_ai']) expect(m, keep).toContain(`'${keep}'`)
  for (const s of fs.readdirSync('src', { recursive: true }).filter(f => /\.(jsx?|mjs)$/.test(f))) {
    const t = fs.readFileSync(`src/${s}`, 'utf8')
    for (const gone of ['scheduler_workflow_run_now', 'scheduler_workflow_preview', "'scholarship_runtime_uat'", "'layer2_profiles'", "'layer2_provider_routes'"]) expect(t, `${s} ${gone}`).not.toContain(gone)
  }
})

test('batch 6: old discovery, acquisition and provider-asset chains dropped; logo upload and read kept', () => {
  const m = fs.readFileSync('supabase/migrations-archive/20261009006100_cf247_cleanup_batch6_old_database.sql', 'utf8')
  expect((m.match(/^drop function /gim) || []).length).toBe(19)
  expect(m).not.toMatch(/^drop function [^;]*\bcascade\b/im)
  expect(m).not.toMatch(/drop\s+(table|schema|view)|truncate/i)
  expect((m.match(/delete\s+from/gi) || []).length).toBe(1)
  expect(m).toContain('delete from pipeline.pilot_nonce_functions')
  for (const g of ['ed266479da8efa5821124e6c667f469e', 'bfb3874c22a6ddc81cbb45ccd404c2be', 'bd8fa77a70e5917a6c90cc0244b3e432', 'fe60ebd2c8040fb74c803c72874f1c92']) expect(m).toContain(g)
  expect(m).toContain("md5(replace(pg_get_functiondef(v_oid), E'\\r', ''))")
  expect(m).not.toMatch(/drop function [^;]*layer2_provider_attempt_start/)
  for (const f of ['provider-asset-upload', 'provider-asset-access']) expect(fs.existsSync(`supabase/functions/${f}`), f).toBe(true)
})

test('batch 7: unused background functions and the scale-qualification chain retired; Reset database removed; capabilities kept', () => {
  const m = fs.readFileSync('supabase/migrations-archive/20261009006200_cf247_cleanup_batch7_old_database.sql', 'utf8')
  expect((m.match(/^drop function /gim) || []).length).toBe(6)
  expect(m).not.toMatch(/^drop function [^;]*\bcascade\b/im)
  expect(m).not.toMatch(/drop\s+(table|schema|view)|truncate/i)
  expect((m.match(/delete\s+from/gi) || []).length).toBe(1)
  for (const g of ['7514962e364c92b93dd5c530d253ca7f', 'ea90e5f5e2cc6c941e1a071d92f683f7', 'e8cd7e428b3862ee55e5fe9f2482bf1a']) expect(m).toContain(g)
  const wf = (fs.readFileSync('.github/workflows/deploy-edge-functions.yml', 'utf8') + EDGE_LIST)
  const retired = wf.match(/RETIRED="([^"]*)"/)[1].split(/\s+/).filter(Boolean)
  for (const f of ['coursefacts-au-qut', 'coursefacts-au-rmit', 'coursefacts-au-uq', 'layer2-scale-qualify-scheduled', 'layer2-screenshot-backfill-scheduled', 'layer3-source-pattern-benchmark', 'layer1-au-completeness', 'pilot-reset']) {
    expect(fs.existsSync(`supabase/functions/${f}`), f).toBe(false)
    expect(retired, f).toContain(f)
  }
  // v2.15.252 (Platform Admin, 12 Oct 2026): the Layer 3 benchmarks were removed with Layer 3 (not on the RETIRED list;
  // the deployed copies are deleted separately by the Platform Admin).
  for (const f of ['provider-contact-discover-scheduled', 'provider-contact-enrich-apollo', 'zoho-course-api', 'website-course-api', 'wix-course-api'])
    expect(fs.existsSync(`supabase/functions/${f}`), f).toBe(true)
  for (const f of ['layer3-intake-benchmark', 'layer3-cf245-tuition-benchmark', 'layer3-contact-benchmark']) expect(fs.existsSync(`supabase/functions/${f}`), f).toBe(false)
  expect(fs.readFileSync('src/lib/supabase.js', 'utf8')).not.toContain('pilot-reset')
  expect(fs.existsSync('src/RegulatorySettings.jsx')).toBe(false) // 18 Oct 2026: unused screen retired
})
