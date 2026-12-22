// Guards: UNTETHER-01 phase 1 Gate A and G3. Account for each input exactly once and preserve the protected overload.
import { test, expect } from '@playwright/test'

// The base branch does not yet include the generator. Discovery must work
// independently. Executing these tests requires the real inventory feature.
let generator
test.beforeAll(async () => {
  generator = await import('../../scripts/untether-inventory.mjs')
})

const snapshot = () => generator.readSnapshot('tests/fixtures/untether/snapshot.sample.json')
const repo = {
  edges: ['coverage-sweep'], edgeText: { 'coverage-sweep': '' }, sharedText: '',
  srcFiles: [{ file: 'src/Screen.jsx', text: 'rpc("admin_reader_read")' }],
  specFiles: [{ file: 'tests/uat/qa.spec.mjs', text: '// Guards: sample' }],
  guideFiles: [{ file: 'src/guide/qa.js', text: 'Guide' }, { file: 'docs/sops/qa.md', text: 'SOP' }],
}
const screens = [{ key: 'qa', page: 'qa', label: 'Sample' }, { key: 'qa.tab', page: 'qa', label: 'Sample tab' }]
const inventory = (snap) => generator.buildInventory(snap, repo, { ...generator.loadRules(), chains: [] }, {  // #2389: live chain roots are not in this fixture
  screens, deployed: ['coverage-sweep', 'qa-deployed-only'] })

test('independent input census includes the deployed-only edge, UI, settings, guides and tests exactly once', () => {
  const snap = snapshot()
  const expected = [
    ...snap.functions.map(f => 'function|' + f.s + '.' + f.n + '(' + f.a + ')'),
    ...snap.relations.map(r => (['v', 'm'].includes(r.k) ? 'view|' : 'table|') + r.s + '.' + r.n),
    ...snap.jobs.map(j => 'job|' + j.n),
    ...snap.settings.map(s => 'setting|' + s.toolset + '.' + s.key),
    ...screens.map(s => 'screen|' + s.key),
    ...repo.specFiles.map(f => 'spec|' + f.file),
    ...repo.guideFiles.map(f => 'guide|' + f.file),
    'edge_function|coverage-sweep', 'edge_function|qa-deployed-only',
    ...['C1', 'C2', 'C3', 'C4', 'C5', 'C6'].map(id => 'core_gap|' + id),
  ]
  const rows = inventory(snap)
  const actual = rows.map(r => r.kind + '|' + r.sig)
  expect(actual.sort()).toEqual(expected.sort())
  expect(new Set(actual).size).toBe(expected.length)
})

test('G3 protects only the listed overload regardless of argument separator spacing', () => {
  const snap = snapshot()
  const fn = { s: 'public', n: 'qa_exact_contract', k: 'f', lang: 'sql', sd: false, len: 1, refs: [], lit: {} }
  snap.functions.push({ ...fn, a: 'uuid, text' }, { ...fn, a: 'text,uuid' })
  snap.consumer.push({ kind: 'function', n: 'public.qa_exact_contract(uuid,text)' })
  const family = inventory(snap).filter(r => r.kind === 'function' && r.name === fn.n)
  expect(family).toHaveLength(2)
  expect(family.find(r => r.sig.includes('(uuid,'))).toMatchObject({ g3: true, cls: 'CONSUMER' })
  expect(family.find(r => r.sig.includes('(text,'))).toMatchObject({ g3: false })
})

for (const side of ['reviewed', 'current']) {
  test('Gate A rejects a duplicate identity on the ' + side + ' side even if the class agrees', () => {
    const rows = inventory(snapshot())
    const csv = generator.csvText(rows)
    expect(generator.compareCsv(csv, rows)).toEqual([])
    const repeated = rows.find(r => r.sig === 'pipeline.orphan_table')
    expect(repeated).toBeDefined()
    const duplicate = [...rows, repeated]
    const differences = side === 'reviewed' ? generator.compareCsv(generator.csvText(duplicate), rows) : generator.compareCsv(csv, duplicate)
    expect(differences.join('\n')).toMatch(/duplicate.*pipeline\.orphan_table|pipeline\.orphan_table.*duplicate/i)
  })
}
