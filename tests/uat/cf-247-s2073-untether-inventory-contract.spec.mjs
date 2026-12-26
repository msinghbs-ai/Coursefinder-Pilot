// Guards: UNTETHER-01 phase 1, Untether-Inventory (Platform Admin approval 19 Dec 2026 20:15 AEDT; V743-UNTETHER-PROGRAMME.md sections 4 to 6): the
// generator gives every object exactly one class from the reviewed rules (G3 first, register status, decided conversions, literal kinds, use),
// carries the gate A lists, never writes a literal value, is deterministic, and its live check fails on any class change; its workflow is
// hand-started, read-only and has no schedule.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { buildInventory, loadRules, readSnapshot, readNamed, csvText, compareCsv, markdown, CLASSES, normSig } from '../../scripts/untether-inventory.mjs'

const snap = readSnapshot('tests/fixtures/untether/snapshot.sample.json')
const rules = loadRules()
// #2389: a chain root that names nothing fails the run, and the live chain roots are not in this fixture, so builds here leave the chains
// out (chain membership is guarded by cf-247-untether-gate-a-chain-closure); the markdown still reads the live chain list.
const buildRules = { ...rules, chains: [] }
const repo = {
  edges: ['website-api-v2', 'layer1-ca-example-programs', 'layer1-cricos', 'coverage-sweep', 'dead-probe'],
  srcFiles: [{ file: 'src/A.jsx', text: 'svc.rpc("admin_reader_read")' }], guideFiles: [{ file: 'src/guide/g.js', text: 'layer3_report_v1' }],
  specFiles: [{ file: 'tests/uat/x.spec.mjs', text: '// Guards: x\nnobody_calls_me_v1' }],
  edgeText: { 'website-api-v2': 'api.courses_list', 'layer1-ca-example-programs': '', 'layer1-cricos': 'layer1_register_load_v1', 'coverage-sweep': '', 'dead-probe': '' }, sharedText: '' }
const screens = [{ key: 'layer2', page: 'layer2', label: 'Layer 2/3' }, { key: 'courses', page: 'courses', label: 'Courses' }]
const build = () => buildInventory(snap, repo, buildRules, { screens })
const cls = (rows, sig) => rows.find((r) => r.sig === sig)?.cls

test('every object gets exactly one known class', () => {
  const rows = build()
  expect(new Set(rows.map((r) => r.key)).size).toBe(rows.length)
  for (const r of rows) expect(CLASSES, r.key).toContain(r.cls)
})

test('the class order: G3 first, register status, decided conversions, literals, use, admin, module', () => {
  const rows = build()
  expect(cls(rows, 'public.website_v2_course(text)')).toBe('CONSUMER')
  // G3 is the exact baseline identity: a schema or name pattern alone is protected, never CONSUMER (PC 22:16)
  const pat = rows.find((r) => r.sig === 'api.courses_list(uuid,text)')
  expect(pat.cls).not.toBe('CONSUMER'); expect(pat.cls).not.toBe('RETIRE'); expect(pat.holds).toContain('g3-pattern-unlisted')
  expect(cls(rows, 'catalogue.campuses')).toBe('CONSUMER')
  expect(cls(rows, 'website-api-v2')).toBe('CONSUMER')
  expect(cls(rows, 'security.old_retiring_v1()')).toBe('RETIRE')
  expect(cls(rows, 'security.layer3_report_v1()')).toBe('RETIRE')
  expect(cls(rows, 'layer1-ca-example-programs')).toBe('CONFIG-SOURCE')
  expect(cls(rows, 'layer1-cricos')).toBe('REGISTER')
  expect(cls(rows, 'security.layer1_register_load_v1(text)')).toBe('REGISTER')
  expect(cls(rows, 'security.fee_reader_one_uni_v1()')).toBe('CONFIG-SOURCE')
  expect(cls(rows, 'security.reader_rule_set_v1(uuid,text,jsonb)')).toBe('CORE')
  expect(cls(rows, 'security.d74_check_v1()')).toBe('CORE')
  expect(cls(rows, 'public.admin_reader_read()')).toBe('ADMIN-READ')
  expect(cls(rows, 'coverage-sweep')).toBe('CORE')
  // edge function sources are scanned for the same literal kinds (counts only)
  const r2 = buildInventory(snap, { ...repo, edgeText: { ...repo.edgeText, 'coverage-sweep': "if (row.iso_alpha2 === 'XX') host = 'https://example.invalid'" } }, buildRules, { screens })
  expect(cls(r2, 'coverage-sweep')).toBe('CONFIG-SOURCE')
  expect(r2.find((r) => r.sig === 'coverage-sweep').lit).toEqual(['host', 'country_branch'])
  expect(cls(rows, 'dead-probe')).toBe('RETIRE')
  expect(cls(rows, 'pipeline.orphan_table')).toBe('RETIRE')
  // a function called only by an unused function is unused too (fixed point); tests alone do not keep anything
  expect(cls(rows, 'security.only_called_by_unused_v1()')).toBe('RETIRE')
  expect(rows.find((r) => r.sig === 'security.nobody_calls_me_v1()').why).toMatch(/named only by tests/)
  expect(rows.filter((r) => r.kind === 'core_gap').map((r) => r.sig)).toEqual(['C1', 'C2', 'C3', 'C4', 'C5', 'C6'])
})

test('jobs, settings, screens, specs and guides follow what they name; paused jobs go to the gate A list', () => {
  const rows = build()
  expect(cls(rows, 'd74-runner')).toBe('CORE')
  expect(cls(rows, 'uni-fee-reader')).toBe('CONFIG-SOURCE')
  expect(cls(rows, 'register-loader')).toBe('REGISTER')
  const paused = rows.filter((r) => r.kind === 'job' && r.decision).map((r) => r.name).sort() // release 56: they stay paused and are classified here
  expect(paused).toEqual(['legacy-layer3', 'paused-worker'])
  // a paused job's target is protected while the list is undecided: neither retired by its family name nor promoted (S3 QA-1 22:08)
  expect(cls(rows, 'security.layer3_validate_v1()')).toBe('UNPLACED')
  expect(rows.find((r) => r.sig === 'security.layer3_validate_v1()').holds).toContain('paused-target')
  expect(rows.find((r) => r.sig === 'legacy-layer3').holds).toEqual(['paused-until-switchover'])
  // a paused job keeps what it calls alive until the Platform Admin decides the list
  expect(cls(rows, 'security.paused_worker_v1()')).not.toBe('RETIRE')
  expect(cls(rows, 'pipeline.batch.d74')).toBe('CORE')
  expect(cls(rows, 'pipeline.batch.l3')).toBe('RETIRE')
  expect(cls(rows, 'layer2')).toBe('RETIRE')
  expect(cls(rows, 'courses')).toBe('ADMIN-READ')
  expect(cls(rows, 'tests/uat/x.spec.mjs')).toBe('RETIRE')
  expect(cls(rows, 'src/guide/g.js')).toBe('RETIRE')
})

test('output carries literal kinds and counts only, gate A sections, and is deterministic', () => {
  const rows = build()
  const csv = csvText(rows)
  expect(csvText(build())).toBe(csv)
  expect(csv).toMatch(/security\.fee_reader_one_uni_v1\(\),[a-z]*,CONFIG-SOURCE,.*uuid:3 host:1/)
  expect(csv).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(csv).not.toMatch(/https?:\/\//)
  const md = markdown(rows, snap, rules, { commit: 'c', rulesMd5: 'r', genMd5: 'g' })
  for (const h of ['## 1. Counts by kind and class', '## 2. Gate A by chain', '### 2.1 Chain `fees`', '### 2.2 Paused jobs (2)', '### 2.3 F7, the alert outbox', '### 2.4 Reader container', '## 3. CORE-GAP', '## 7. UNPLACED']) expect(md).toContain(h)
  expect(md).toContain('Never edit by hand')
})

test('the live check passes on the same classes and fails on any class change', () => {
  const rows = build()
  const csv = csvText(rows)
  expect(compareCsv(csv, rows)).toEqual([])
  const changed = csv.replace('security.d74_check_v1(),,CORE', 'security.d74_check_v1(),,RETIRE')
  expect(compareCsv(changed, rows)).toEqual(['changed: function|security.d74_check_v1()'])
  const missing = csv.split('\n').filter((l) => !l.includes('pipeline.orphan_table')).join('\n')
  expect(compareCsv(missing, rows)).toEqual(['new: table|pipeline.orphan_table'])
})

test('the snapshot is read-only and the workflow is hand-started with no schedule', () => {
  const sql = fs.readFileSync('scripts/untether/snapshot.sql', 'utf8').replace(/--[^\n]*/g, '').replace(/'(?:[^']|'')*'/g, "''")
  expect(sql).not.toMatch(/\b(insert|update|delete|create|alter|drop|truncate|grant|call|perform)\b/i)
  expect(sql).not.toMatch(/'src',\s*f\.src|prosrc'/)
  const wf = fs.readFileSync('.github/workflows/untether-inventory.yml', 'utf8')
  expect(wf).toMatch(/on:\n  workflow_dispatch:/)
  expect(wf).not.toMatch(/^\s*(schedule|push|pull_request):/m)
  expect(wf).toContain('scripts/ci/load-gate.sh job')
  // it writes only to its own never-merged snapshot branch (as the component register does), and only on a generating run
  expect(wf).toMatch(/contents: write/)
  const pushes = [...wf.matchAll(/git push[^\n]*/g)].map((m) => m[0])
  expect(pushes).toEqual(['git push -f origin untether-inventory-snapshot'])
  expect(wf).toMatch(/if: \$\{\{ inputs\.check != 'true' \}\}\n\s+run: \|\n\s+git config/)
})

// Gate A HOLD corrections (SS-Programme-Control 19 Dec 2026 21:16 and 22:16; S3-Build QA-1 22:08).
const fnRow = (s, n, a = '', over = {}) => ({ s, n, a, k: 'f', lang: 'plpgsql', sd: true, len: 1, refs: [], lit: {}, ...over })
const fresh = () => JSON.parse(JSON.stringify(snap))

test('every UI root counts as a caller, and an RPC with no function is an unresolved reference with a hold', () => {
  const s = fresh(); s.functions.push(fnRow('public', 'admin_other_screen_v1'))
  const r = buildInventory(s, { ...repo, srcFiles: [...repo.srcFiles, { file: 'admin/src/screens/X.jsx', text: "useRpc('admin_other_screen_v1'); svc.rpc('admin_gone_v1')" }] }, buildRules, { screens })
  const used = r.find((x) => x.sig === 'public.admin_other_screen_v1()')
  expect(used.ui).toEqual(['admin/src/screens/X.jsx']); expect(used.cls).not.toBe('RETIRE')
  const gone = r.find((x) => x.kind === 'unresolved_rpc' && x.sig === 'admin_gone_v1')
  expect(gone.cls).toBe('UNPLACED'); expect(gone.holds).toEqual(['unresolved-reference']); expect(gone.ui).toEqual(['admin/src/screens/X.jsx'])
  expect(rules.ui_roots).toEqual(['src', 'admin/src', 'portal/src'])
})

test('a mutating admin control is not ADMIN-READ; a read is', () => {
  const s = fresh()
  s.functions.push(fnRow('security', 'model_status_set_v1', '', { w: true }), fnRow('public', 'admin_model_status_v1', 'text', { refs: ['model_status_set_v1'] }), fnRow('public', 'admin_model_list_v1', '', { vol: 's' }), fnRow('public', 'admin_model_peek_v1'))
  const r = buildInventory(s, { ...repo, srcFiles: [{ file: 'src/M.jsx', text: "rpc('admin_model_status_v1'); rpc('admin_model_list_v1'); rpc('admin_model_peek_v1')" }] }, buildRules, { screens })
  expect(cls(r, 'public.admin_model_status_v1(text)')).not.toBe('ADMIN-READ')
  expect(cls(r, 'public.admin_model_list_v1()')).toBe('ADMIN-READ')
  // release 53 §2.4: volatile with no write found is not proof; it stays UNPLACED and held
  const peek = r.find((x) => x.sig === 'public.admin_model_peek_v1()')
  expect([peek.cls, peek.rule]).toEqual(['UNPLACED', 'admin-unproven']); expect(peek.holds).toContain('admin-read-unproven')
})

test('a kept caller outranks a retired family; register-active, F7, future grace and G3 dependencies are held', () => {
  const s = fresh()
  s.relations.push({ s: 'search', n: 'enrichment_gate_example', k: 'r', est: 1 })
  s.functions.push(fnRow('security', 'd74_reads_gate_v1', '', { refs: ['enrichment_gate_example'] }))
  s.jobs.push({ n: 'd74-gate-runner', active: true, schedule: '1 * * * *', refs: ['d74_reads_gate_v1'], edge_fn: null })
  s.functions.push(fnRow('security', 'layer3_left_active_v1'))
  s.functions.push(fnRow('security', 'platform_alerts_take_v1', 'text'))
  s.functions.push(fnRow('security', 'old_with_grace_v1'))
  s.functions.find((f) => f.n === 'website_v2_course').refs = ['consumer_helper_v1']
  s.functions.push(fnRow('security', 'consumer_helper_v1'))
  s.register.push({ kind: 'function', n: 'security.layer3_left_active_v1', status: 'active' }, { kind: 'function', n: 'security.platform_alerts_take_v1', status: 'retiring', retire_after: '2026-12-01' },
    { kind: 'function', n: 'security.old_with_grace_v1', status: 'retiring', retire_after: '2099-01-01' })
  const r = buildInventory(s, repo, buildRules, { screens })
  const gate = r.find((x) => x.sig === 'search.enrichment_gate_example')
  expect(gate.cls).not.toBe('RETIRE'); expect(gate.rule).toBe('family-kept')
  const act = r.find((x) => x.sig === 'security.layer3_left_active_v1()')
  expect(act.cls).toBe('RETIRE'); expect(act.holds).toContain('register-active'); expect(act.eligible).toBe(false)
  expect(r.find((x) => x.sig === 'security.platform_alerts_take_v1(text)').holds).toContain('f7')
  expect(r.find((x) => x.sig === 'security.old_with_grace_v1()').holds).toContain('future-grace')
  const dep = r.find((x) => x.sig === 'security.consumer_helper_v1()')
  expect(dep.holds).toContain('g3-dependency'); expect(dep.cls).not.toBe('RETIRE')
  // release 53 §2.2: no static caller is held whatever the class; a RETIRE object whose caller is itself RETIRE can be eligible
  const fam = r.find((x) => x.sig === 'security.layer3_report_v1()')
  expect(fam.cls).toBe('RETIRE'); expect(fam.holds).toContain('no-static-caller'); expect(fam.eligible).toBe(false)
  expect(r.find((x) => x.sig === 'security.only_called_by_unused_v1()').eligible).toBe(true)
})

test('G3 is the exact baseline: an unlisted overload of a consumer-named function is not CONSUMER', () => {
  const s = fresh(); s.functions.push(fnRow('public', 'website_v2_qa_exact', 'uuid'), fnRow('public', 'website_v2_qa_exact', 'text'))
  s.consumer.push({ kind: 'function', n: 'public.website_v2_qa_exact(uuid)' })
  const r = buildInventory(s, repo, buildRules, { screens })
  expect(cls(r, 'public.website_v2_qa_exact(uuid)')).toBe('CONSUMER')
  const other = r.find((x) => x.sig === 'public.website_v2_qa_exact(text)')
  expect(other.cls).not.toBe('CONSUMER'); expect(other.cls).not.toBe('RETIRE'); expect(other.holds).toContain('g3-pattern-unlisted')
})

test('G3 identity ignores a schema qualifier on an argument type, never on the function itself', () => {
  const s = fresh(); s.functions.push(fnRow('api', 'vector_candidates_qa', 'vector,text')); s.consumer.push({ kind: 'function', n: 'api.vector_candidates_qa(extensions.vector, text)' })
  expect(cls(buildInventory(s, repo, buildRules, { screens }), 'api.vector_candidates_qa(vector,text)')).toBe('CONSUMER')
  expect(normSig('public.f(extensions.vector, character varying)')).toBe('public.f(vector,character varying)')
  expect(normSig('other.f(uuid)')).toBe('other.f(uuid)')
})

test('a register loader holding a strong literal is CONFIG-SOURCE, not REGISTER', () => {
  const r = buildInventory(snap, { ...repo, edgeText: { ...repo.edgeText, 'layer1-cricos': "if (row.country_code === 'XX') flag()" } }, buildRules, { screens })
  expect(cls(r, 'layer1-cricos')).toBe('CONFIG-SOURCE')
})

test('the live check catches a deployment removal and a moved dependency; reviewed dispositions carry evidence', () => {
  const rows = buildInventory(snap, repo, buildRules, { screens, deployed: ['coverage-sweep', 'website-api-v2'] })
  const csv = csvText(rows)
  const gone = buildInventory(snap, repo, buildRules, { screens, deployed: ['website-api-v2'] })
  expect(compareCsv(csv, gone)).toContain('changed: edge_function|coverage-sweep')
  const s = fresh(); s.functions.find((f) => f.n === 'd74_check_v1').refs = []; s.functions.find((f) => f.n === 'admin_reader_read').refs.push('reader_rule_set_v1')
  expect(compareCsv(csv, buildInventory(s, repo, buildRules, { screens, deployed: ['coverage-sweep', 'website-api-v2'] }))).toContain('changed: function|security.reader_rule_set_v1(uuid,text,jsonb)')
  const d = loadRules().dispositions
  expect(d.length).toBeGreaterThan(0)
  for (const x of d) { expect(x.evidence, x.object).toBeTruthy(); expect(CLASSES).toContain(x.class) }
  expect(d.map((x) => x.object)).toEqual(expect.arrayContaining(['website-reference-cache', 'consumer-reference-bundle-refresh', 'fee-plausibility-guard', 'lessons-hold', 'mdg-evaluate', 'search.enrichment_source_gates']))
})

test('fail closed: a missing snapshot section, an empty deployed list and a hidden exit status all stop the run', () => {
  const bad = JSON.parse(fs.readFileSync('tests/fixtures/untether/snapshot.sample.json', 'utf8')); delete bad[0].snapshot.triggers
  fs.mkdirSync('test-results', { recursive: true }); fs.writeFileSync('test-results/untether-bad.json', JSON.stringify(bad)); fs.writeFileSync('test-results/untether-empty.json', '[]')
  expect(() => readSnapshot('test-results/untether-bad.json')).toThrow(/triggers/)
  let code = 0
  try { execFileSync('node', ['scripts/untether-inventory.mjs', '--snapshot', 'tests/fixtures/untether/snapshot.sample.json', '--deployed', 'test-results/untether-empty.json', '--out', 'test-results/untether-out'], { stdio: 'pipe' }) } catch (e) { code = e.status }
  expect(code).not.toBe(0)
  const wf = fs.readFileSync('.github/workflows/untether-inventory.yml', 'utf8')
  expect(wf).not.toContain("echo '[]'")
  expect((wf.match(/set -o pipefail/g) || []).length).toBe(3)  // generate, live check and the phase 7 allow-list guard (release 148)
})

// COORD-S1 release 53 §2 and release 56 (Gate A HOLD corrections)
test('G3 distinguishes same-named types; only the reviewed alias extensions.vector = vector matches (S3-Build QA-1 lookup_qa)', () => {
  const s = fresh()
  s.consumer.push({ kind: 'function', n: 'api.lookup_qa(alpha.code)' })
  s.functions.push(fnRow('api', 'lookup_qa', 'beta.code'))
  const read = () => buildInventory(s, repo, buildRules, { screens }).filter((r) => r.name === 'lookup_qa')
  expect(read().map((r) => r.cls)).not.toContain('CONSUMER')
  s.functions.push(fnRow('api', 'lookup_qa', 'alpha.code'))
  expect(new Set(read().map((r) => r.key)).size).toBe(2)
  expect(read().filter((r) => r.cls === 'CONSUMER').map((r) => r.fn.a)).toEqual(['alpha.code'])
  expect(normSig('api.v(extensions.vector, text)')).toBe('api.v(vector,text)')
  expect(normSig('api.v(other.vector)')).toBe('api.v(other.vector)')
})

test('every active cron job is held; what a CONFIG-SOURCE edge names is held; a hold carries to settings, specs and guides that name it', () => {
  const r = buildInventory(snap, { ...repo, edgeText: { ...repo.edgeText, 'layer1-ca-example-programs': 'select security.d74_check_v1()' }, specFiles: [...repo.specFiles, { file: 'tests/uat/y.spec.mjs', text: '// Guards: y\nlayer3_report_v1' }] }, buildRules, { screens })
  for (const j of r.filter((x) => x.kind === 'job' && x.job.active)) expect(j.holds, j.name).toContain('active-job')
  expect(r.find((x) => x.sig === 'security.d74_check_v1()').holds).toContain('config-source-edge-caller')
  const spec = r.find((x) => x.sig === 'tests/uat/y.spec.mjs')
  expect(spec.cls).toBe('RETIRE'); expect(spec.holds).toEqual(['named-object-held']); expect(spec.eligible).toBe(false)
  const setting = r.find((x) => x.sig === 'pipeline.batch.l3')
  expect(setting.cls).toBe('RETIRE'); expect(setting.eligible).toBe(false)
})

test('a chain is its named roots and what they call (call graph, not names); its jobs follow', () => {
  const rr = { ...rules, chains: [{ id: 'qa', label: 'QA chain', roots: ['d74_check_v1'], evidence: 'fixture' }], chain_depth: 2 }
  const r = buildInventory(snap, repo, rr, { screens })
  const chain = (sig) => r.find((x) => x.sig === sig)?.chain
  expect([chain('security.d74_check_v1()'), chain('security.reader_rule_set_v1(uuid,text,jsonb)'), chain('pipeline.reader_rules'), chain('d74-runner')]).toEqual(['qa', 'qa', 'qa', 'qa'])
  expect(chain('security.layer3_report_v1()')).toBeUndefined()
  expect(rules.chains.map((c) => c.id)).toEqual(['fees'])
})


// COORD-S1 release 243 §2 (Untether-Cutover): the on-demand keep list is CORE, and an object named in the on-demand documents or a lane
// mailbox of the last 30 days is never RETIRE without a named replacement.
test('an object named in the on-demand documents is never RETIRE without a named replacement; ordinary words name nothing', () => {
  const plain = build()
  expect(cls(plain, 'security.nobody_calls_me_v1()')).toBe('RETIRE')
  const namedDocs = [{ file: 'S1-BUILD-TO-COORD-S1.md', text: 'lanes call `nobody_calls_me_v1` by hand; courses and campuses are words' }]
  const rows = buildInventory(snap, repo, buildRules, { screens, namedDocs })
  const r = rows.find((x) => x.sig === 'security.nobody_calls_me_v1()')
  expect(r.cls).toBe('UNPLACED'); expect(r.rule).toBe('named-in-use'); expect(r.holds).toContain('named-in-use'); expect(r.why).toContain('S1-BUILD-TO-COORD-S1.md')
  // a register replacement is a named replacement: that object stays RETIRE even when a document names it
  const s = fresh(); const reg = (s.register || []).find((x) => x.status === 'retiring')
  if (reg) {
    reg.replaced_by = 'security.new_route_v1'
    const rr = buildInventory(s, repo, buildRules, { screens, namedDocs: [{ file: 'm.md', text: reg.n }] }).find((x) => x.reg === reg || x.reg?.n === reg.n)
    if (rr) expect(rr.cls).toBe('RETIRE')
  }
  // only identifier-shaped words count, so a document full of English changes nothing
  const words = buildInventory(snap, repo, buildRules, { screens, namedDocs: [{ file: 'w.md', text: 'every course and campus and provider' }] })
  expect(csvText(words)).toBe(csvText(plain))
  expect(markdown(rows, snap, rules, { rulesMd5: 'x', genMd5: 'y' })).toContain('## 6.2a Named in on-demand documents and lane mailboxes (1)')
})

test('the keep list is CORE with evidence, settings honour a disposition, and the live run reads the named documents fail closed', () => {
  const d = loadRules().dispositions
  const core = new Set(d.filter((x) => x.class === 'CORE').map((x) => x.object.replace(/\(.*$/, '')))
  for (const n of ['security.ondemand_api_v1', 'public.ondemand_api_v1', 'security.ondemand_api_key_issue_v1', 'public.svc_basic_admit_now_v1', 'ondemand-run',
    'ondemand-crawl', 'ondemand-reader-callback', 'fee-schedule-etl', 'security.course_page_rebind_v2', 'security.unifinder_run_v1', 'security.gap_closure_summary_v1',
    'security.value_withdraw_v1', 'security.aer_container_submit_v1', 'pipeline.svc_pilot_submit_nonce', 'pipeline.unifinder.daily_cap_usd']) expect(core, n).toContain(n)
  const keys = d.map((x) => `${x.kind}|${x.object}`)
  expect(new Set(keys).size).toBe(keys.length)
  const settingRules = { ...buildRules, dispositions: [{ kind: 'setting', object: 'pipeline.batch.l3', class: 'CORE', module: 'Platform', reason: 'kept', evidence: 'test' }] }
  expect(cls(buildInventory(snap, repo, settingRules, { screens }), 'pipeline.batch.l3')).toBe('CORE')
  const wf = fs.readFileSync('.github/workflows/untether-inventory.yml', 'utf8')
  expect(wf).toContain('--named "$RUNNER_TEMP/named.txt" --commit "$GITHUB_SHA" --out out')
  expect(wf).toContain('--named "$RUNNER_TEMP/named.txt" --check')
  expect(wf).toMatch(/MANDATE-ONDEMAND-V743\.md ONDEMAND-PIPELINE-V743\.md; do grep -q .*fail closed/)
  expect(wf).toContain("git log --since='30 days ago' --name-only --format= -- ':(glob)**/mailbox/*.md'")
  const empty = `${test.info().outputDir}/empty-named.txt`; fs.mkdirSync(test.info().outputDir, { recursive: true }); fs.writeFileSync(empty, '\n')
  expect(() => readNamed(empty)).toThrow(/fail closed/)
})
