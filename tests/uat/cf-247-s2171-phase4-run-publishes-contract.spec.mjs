// Guards: CF-247 s2171 (COORD-S1 release 162 item 1, Untether-Equivalence): a phase 4 run publishes its own report readable without the artifact host: one row per case (provider, field, harness, evidence, old and new value, class proposed, fault reason) in pipeline.untether_phase4_run_cases with a read function, and PHASE4-RUN-<run id>.md in the run summary and the job log, with no cross-repository token and no pull request from the run (release 186 item 1); the artifact upload stays and case values never enter the artifact or the log
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import * as E from '../../scripts/untether/equivalence.mjs'
import * as P from '../../scripts/untether/publish-run.mjs'

const MIG = fs.readFileSync('supabase/migrations/20261217201900_cf247_s2171_phase4_run_cases.sql', 'utf8')
const WF = fs.readFileSync('.github/workflows/untether-equivalence.yml', 'utf8')
const PUB = fs.readFileSync('scripts/untether/publish-run.mjs', 'utf8')
const PROV = '11111111-1111-4111-8111-111111111111', EV = '22222222-2222-4222-8222-222222222222'

const results = {
  list: { rows: [
    { provider_id: PROV, evidence_id: EV, equal: true, backed: true, dispatched: true, today: { band: 'x' }, c1: { band: 'x' } },
    { provider_id: PROV, evidence_id: EV, equal: false, backed: true, dispatched: true, today: { band: 'x' }, c1: { band: 'y' }, resliced: false },
  ] },
  accordion: { rows: [{ provider_id: PROV, evidence_id: EV, equal: false, backed: false, dispatched: false, answer: { refusal: E.CONFIG_REFUSALS?.[0] ?? 'NO_CONFIG' }, today: null, c1: null }] },
  fee_schedule_block: { rows: [{ provider_id: PROV, registration: 'reg-key', evidence_id: null, equal: false, backed: false, dispatched: false, answer: { refusal: 'FEE_SCHEDULE_COPY_MISSING' } }] },
}

test('one row per case, matches included, with field, old and new value, class, proposed class and fault reason', () => {
  const rows = E.caseRows(results)
  expect(rows).toHaveLength(4)
  expect(rows.map((r) => [r.harness, r.case_no])).toEqual([['list', 0], ['list', 1], ['accordion', 0], ['fee_schedule_block', 0]])
  const [m, d] = rows
  expect(m).toMatchObject({ harness: 'list', field: 'english', class: 'match', proposed_class: null, old_value: { band: 'x' }, new_value: { band: 'x' }, fault_reason: null })
  expect(d).toMatchObject({ class: 'review', proposed_class: null, old_value: { band: 'x' }, new_value: { band: 'y' }, resliced: false })
  const fee = rows.find((r) => r.harness === 'fee_schedule_block')
  expect(fee).toMatchObject({ field: 'fees', case_key: 'reg-key' })
  for (const r of rows) expect(['match', 'config_gap', 'review', 'run_fault']).toContain(r.class)
  // fields come from the harness definitions, never typed per case
  expect(E.harnessField('accordion')).toBe('aer')
  expect(E.harnessField('term_date_join')).toBe('intakes')
  expect(E.harnessField('pdf_cell_grid')).toBe(E.PDF_HARNESS.field)
  expect(E.harnessField('official_link_identity')).toBe('all')
})

test('the run proposes (a) only for a configuration refusal; a run fault carries its reason', () => {
  const rows = E.caseRows({ x: { rows: [
    { equal: false, dispatched: false, answer: { refusal: 'CFG' } },
  ] } })
  expect(rows[0].proposed_class === 'a').toBe(rows[0].class === 'config_gap')
  for (const r of E.caseRows(results)) {
    if (r.class === 'run_fault') expect(r.fault_reason).toBe(r.refusal)
    else expect(r.fault_reason).toBeNull()
    if (r.class !== 'config_gap') expect(r.proposed_class).toBeNull()
  }
})

test('stored rows: ids kept only when they are ids; chunks; one dollar-quoted literal the JSON cannot close', () => {
  const s = P.storeRow({ harness: 'list', case_no: 3, provider_id: 'not-an-id', evidence_id: EV, class: 'review', case_key: 'k'.repeat(400) })
  expect(s.provider_id).toBeNull()
  expect(s.evidence_id).toBe(EV)
  expect(s.case_key).toHaveLength(300)
  expect(P.chunks(Array.from({ length: 1201 }, (_, i) => i), 500).map((c) => c.length)).toEqual([500, 500, 201])
  const sql = P.storeSql(123, 'b'.repeat(64), 'a'.repeat(64), [{ old_value: 'has $cases$ inside' }])
  expect(sql).toMatch(/^select public\.svc_untether_phase4_cases_store_v1\(123::bigint, 'b{64}', 'a{64}', \$casesx\$/)
  expect(() => P.storeSql('1; drop', 'b'.repeat(64), 'a'.repeat(64), [])).toThrow()
  expect(() => P.storeSql(1, 'b'.repeat(64), 'nope', [])).toThrow()
})

test('PHASE4-RUN-<id>.md carries the report, the counts and the fault list, and no case value', () => {
  const r = { pin: 'p'.repeat(64), set: { cohort: 'c', cutoff: '2026-01-01T00:00:00Z', digest: 'a'.repeat(64) }, elapsed_s: 9,
    total: { match: 5, config_gap: 1, review: 2, run_fault: 2 },
    rows: [{ harness: 'list', class: 'run_fault', refusal: 'STORED_COPY_UNREADABLE', today: { secret: 'page text' } },
           { harness: 'list', class: 'run_fault', refusal: 'STORED_COPY_UNREADABLE' }] }
  const md = P.runMarkdown(77, r, '# Untether-Equivalence difference report', 10, 'https://example.test/run/77')
  expect(md).toContain('# Phase 4 run 77')
  expect(md).toContain('Cases: 10 · match 5 · config gap 1 · review 2 · run faults 2')
  expect(md).toContain('security.untether_phase4_run_cases_v1(77)')
  expect(md).toContain('| list | STORED_COPY_UNREADABLE | 2 |')
  expect(md).not.toContain('page text')
})

test('the table, the store and the read function: service role only, one row per run, harness and case', () => {
  expect(MIG).toContain('create table if not exists pipeline.untether_phase4_run_cases (')
  expect(MIG).toContain('unique (run_id, harness, case_no)')
  expect(MIG).toMatch(/comment on table pipeline\.untether_phase4_run_cases is /)
  expect(MIG).toContain("class text not null check (class in ('match', 'config_gap', 'review', 'run_fault'))")
  expect(MIG).toContain("proposed_class text check (proposed_class in ('a', 'b', 'c'))")
  expect(MIG).toContain('alter table pipeline.untether_phase4_run_cases enable row level security;')
  expect(MIG).toContain('on conflict (run_id, harness, case_no) do nothing;')
  expect(MIG).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'")
  for (const f of ['public.svc_untether_phase4_cases_store_v1(bigint, text, text, jsonb)', 'security.untether_phase4_run_cases_v1(bigint)']) expect(MIG).toContain(`revoke all on function ${f} from public, anon, authenticated;`)
  for (const k of ['provider_id uuid', 'field text', 'harness text', 'evidence_id uuid', 'old_value jsonb', 'new_value jsonb', 'fault_reason text']) expect(MIG).toContain(k)
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('the workflow stores the cases and writes the report to the run summary and the log, with no cross-repository token; the artifact stays; values stay out of it', () => {
  expect(WF).toContain('--cases "$RUNNER_TEMP/cases.jsonl"')  // outside out/, so never uploaded
  expect(WF).toContain('node scripts/untether/publish-run.mjs store --run-id "${{ github.run_id }}"')
  expect(WF).toContain('node scripts/untether/publish-run.mjs markdown --run-id "$id"')
  expect(WF).toContain('cat "$RUNNER_TEMP/run.md" >> "$GITHUB_STEP_SUMMARY"')
  expect(WF).toContain('echo "----- begin PHASE4-RUN-$id.md')
  // release 186 item 1: no token for another repository, no clone, push or pull request from the run
  expect(WF).not.toMatch(/ADMIN_REPO_TOKEN|x-access-token|git push|api\.github\.com\/repos\/msinghbs-ai\/coursefinder-admin/)
  expect(WF).toContain('name: untether-equivalence-report')
  // release 212 §4 (s2188): a fee-only run (mode fee) stores and publishes its rows the same way; a pin run stores nothing
  expect(WF.match(/if: \$\{\{ always\(\) && inputs\.mode != 'pin' && hashFiles\('out\/DIFFERENCE-REPORT\.json'\) != '' \}\}/g)).toHaveLength(2)
  // the comparison stays read-only; the only write is the run's own report rows
  expect(fs.readFileSync('scripts/untether/equivalence.mjs', 'utf8')).toContain("body: JSON.stringify({ query: 'set transaction read only; ' + sql })")
  expect(PUB.match(/svc_untether_phase4_cases_store_v1/g).length).toBeGreaterThan(0)
  expect(PUB).not.toMatch(/\b(insert into|update [a-z_.]+ set|delete from)\b/i)
})
