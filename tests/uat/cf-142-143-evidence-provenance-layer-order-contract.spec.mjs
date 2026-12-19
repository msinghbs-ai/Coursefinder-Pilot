// Guards: CF-142/143 targeted source contract — Evidence acquisition provenance and stable L1→L4 navigation.
// CF-142/143 targeted source contract — Evidence acquisition provenance and stable L1→L4 navigation.
import fs from'node:fs/promises'
import{test,expect}from'@playwright/test'
import{buildOnce}from'./support/build-once.mjs'

test.describe('CF-142/143 provenance and navigation order',()=>{
 test('Evidence provenance enhancer and fixed Layer sequence remain wired',async()=>{
  const[index,nav,evidence,migration]=await Promise.all([
   fs.readFile('index.html','utf8'),
   fs.readFile('src/nav-map.js','utf8'),
   fs.readFile('src/EvidenceWorkspace.jsx','utf8'),
   fs.readFile('supabase/migrations-archive/20260904060000_cf_142_evidence_acquisition_provenance.sql','utf8'),
  ])
  // v2.15.107: the fixed Layer 1 > 2 > 3 > 4 order is declared once in nav-map.js (Data pipeline section);
  // the page script that reordered menu buttons (layer2-navigation-restore.js) is gone and nothing injects menu entries.
  // v2.15.252 (Platform Admin, 12 Oct 2026): Layer 3 retired, so the order is Layer 1 > 2 > 4.
  // UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): the order follows the v7.4.3 flow, Sources > Readers > Admission, declared once in nav-map.js
  expect(nav).toContain("{ label: 'Sources', pages: ['layer1', 'evidence'] }")
  expect(nav).toContain("{ label: 'Readers', pages: ['readers'] }")
  expect(nav).toContain("{ label: 'Admission', pages: ['layer4', 'delivery', 'coverage', 'governance'] }")
  expect(nav.indexOf("label: 'Sources'")).toBeLessThan(nav.indexOf("label: 'Readers'")); expect(nav.indexOf("label: 'Readers'")).toBeLessThan(nav.indexOf("label: 'Admission'"))
  expect(index).not.toContain('layer2-navigation-restore')
  // v2.15.293 (Platform Admin, 19 Oct 2026: the Evidence panel was bloated and hard to read): the Acquisition provenance box is gone.
  // The panel says how the page was read in one line ("Read on <date>, through Firecrawl | fetched directly") from admin_evidence_summary.
  expect(evidence).not.toContain('Acquisition provenance')
  expect(evidence).not.toContain('AcquisitionProvenance')
  expect(evidence).toContain('api.evidenceSummary(id)')
  expect(evidence).toContain("if(x==='firecrawl')return'through Firecrawl';if(x==='direct')return'fetched directly'")
  expect(index).not.toContain('evidence-acquisition-provenance-entry')
  expect(migration).toContain('admin_evidence_acquisition_provenance')
  expect(migration).toContain("'stored_evidence_derived'")
  expect(migration).toContain("'live_acquisition'")
  const output=buildOnce()
  expect(output).toContain('built in')
 })
})
