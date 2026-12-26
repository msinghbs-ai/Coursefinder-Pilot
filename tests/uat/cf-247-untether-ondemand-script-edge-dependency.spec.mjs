// Guards: UNTETHER-01 single cutover, releases 250 §2 and 253 §3. An edge function kept for an on-demand script must keep its RPC too.
import { test, expect } from '@playwright/test'
import { buildInventory, loadRules, readSnapshot, toCsvRows } from '../../scripts/untether-inventory.mjs'

// Step 2 fixture only. The script names the edge, never the RPC. Use the same pair
// as the UI control in cf-247-untether-cutover-code-callers.spec.mjs.
async function switchPlan(script) {
  const { buildManifest } = await import('../../scripts/untether/cutover-manifest.mjs')
  const snap = readSnapshot('tests/fixtures/untether/snapshot.sample.json')
  const repo = {
    edges: ['invented-old-loader'],
    edgeText: { 'invented-old-loader': "svc.rpc('nobody_calls_me_v1')" },
    srcFiles: [], workerFiles: [], workflowFiles: [], guideFiles: [], specFiles: [], sharedText: ''
  }
  const files = [
    { file: 'scripts/qa-ondemand.mjs', text: script },
    { file: '.github/workflows/qa-empty.yml', text: '' }
  ]
  const rows = buildInventory(snap, repo, { ...loadRules(), chains: [] }, { screens: [], namedDocs: [] })
  return buildManifest(toCsvRows(rows), 'fixture', files).retiring.map(x => x.kind + '|' + x.name)
}

test('an on-demand script keeps the edge and its otherwise unreferenced RPC together at cutover', async () => {
  const edge = 'edge_function|invented-old-loader'
  const rpc = 'function|security.nobody_calls_me_v1'
  const control = await switchPlan("svc.functions.invoke('invented-old-loader-extra')")
  expect(control).toContain(edge)
  expect(control).toContain(rpc)

  const retiring = await switchPlan("svc.functions.invoke('invented-old-loader')")
  expect(retiring).not.toContain(edge)
  expect(retiring).not.toContain(rpc)
})
