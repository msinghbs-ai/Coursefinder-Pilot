// Guards: UNTETHER-01 §4 amendment 26 Dec 2026 and release 243 §2. A named on-demand dependency without a registered replacement must survive the switch, even when no static caller is visible.
import { test, expect } from '@playwright/test'
import { buildInventory, loadRules, readSnapshot, toCsvRows } from '../../scripts/untether-inventory.mjs'

async function retirementList(text) {
  const { buildManifest } = await import('../../scripts/untether/cutover-manifest.mjs')
  const snap = readSnapshot('tests/fixtures/untether/snapshot.sample.json')
  const base = snap.functions.find(x => x.n === 'nobody_calls_me_v1')
  snap.functions.push({ ...base, n: 'qa_discovery_stage_v1', refs: [], lit: { host: 1 } })
  snap.settings.push({ toolset: 'pipeline', key: 'qa_discovery.enabled', used_by: 'only_called_by_unused_v1' })
  const repo = { edges: [], edgeText: {}, srcFiles: [], specFiles: [], guideFiles: [], sharedText: '' }
  const rules = { ...loadRules(), chains: [] }
  const rows = buildInventory(snap, repo, rules, { screens: [], namedDocs: [{ file: 'ONDEMAND-PIPELINE-V743.md', text }] })
  const csv = toCsvRows(rows)
  const names = buildManifest(csv, 'fixture').retiring.map(x => x.kind + '|' + x.name)
  return { names, csv }
}

test('a workflow handler named only by the on-demand guide stays off the retirement list without hiding its literals', async () => {
  const handler = 'function|security.qa_discovery_stage_v1'
  const control = await retirementList('Unrelated workflow')
  expect(control.names).toContain(handler)
  const named = await retirementList('Step 2a calls security.qa_discovery_stage_v1 through a workflow.')
  expect(named.csv.find(x => x.object === 'security.qa_discovery_stage_v1()')?.literal_kinds).toContain('host:1')
  expect(named.names).not.toContain(handler)
})

test('a dotted on-demand setting is protected by its full name even when its only static user retires', async () => {
  const setting = 'setting|qa_discovery.enabled'
  const control = await retirementList('Read qa_discovery.disabled')
  expect(control.names).toContain(setting)
  const named = await retirementList('Read qa_discovery.enabled')
  expect(named.names).toContain('function|security.only_called_by_unused_v1')
  expect(named.names).not.toContain(setting)
})
