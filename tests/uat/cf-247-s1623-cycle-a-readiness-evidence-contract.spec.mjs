// Guards: CF-247 s1623 (COORD-20261204-121, PR-F): the intended reader build is confirmed by the Platform Admin and pinned, never inferred from the latest job; new qualifications are bound to the tested build (additive keys) and earlier ones report "not bound to a build"; C23 evidence (complete receipts, a source outcome per key, an acknowledged revision per admitted course, read-back on Website v3 and Zoho v3) is read only and kept apart from the cycle guard; the Cycle A pack covers Curtin v2, Sydney v5, ANU v3, Adelaide v4 and Murdoch v1 with UTS held out, and bounded regression is a recommendation, not a criterion
// CF-247 s1623. supabase/migrations/20261213083000_cf247_s1623_cycle_a_readiness_evidence_pack.sql; supabase/tests/s1623_cycle_a_readiness.sql; scripts/ci/db-test.sh
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213083000_cf247_s1623_cycle_a_readiness_evidence_pack.sql', 'utf8')
const T = fs.readFileSync('supabase/tests/s1623_cycle_a_readiness.sql', 'utf8')
const R = fs.readFileSync('scripts/ci/db-test.sh', 'utf8')
const W = fs.readFileSync('.github/workflows/db-integration-test.yml', 'utf8')
const fn = (name) => { const i = M.indexOf(`create or replace function ${name}(`); return M.slice(i, M.indexOf('$function$;', i)) }

test('the functions the binding reads are checked first; nothing of PR-A, PR-B or the cycle controller is replaced or called', () => {
  expect(M).toContain("<> '39c453a5020452180c86e0210f8445b2' then")
  expect(M).toContain("<> '373bdbf63d8b3fbcb74141c3600f7d0d' then")
  for (const f of ['svc_reader_job_results_v1', 'svc_reader_job_finish_v1', 'mdg_cycle_start_v1', 'mdg_cycle_admit_v1', 'mdg_cycle_step_v1', 'uni_adapter_mapping_qualify_v1', 'uni_adapter_mapping_save_v1'])
    expect(M, f).not.toMatch(new RegExp(`create or replace function [a-z]+\\.${f}\\(`))
  for (const f of ['mdg_cycle_start_v1(', 'mdg_cycle_admit_v1(', 'mdg_cycle_step_v1(']) {
    expect(M.replace(/^--.*$/gm, ''), f).not.toContain(`security.${f}`)
    expect(T.replace(/^--.*$/gm, ''), f).not.toContain(`security.${f}`)
  }
})

test('(1) the build is a setting set only by the Platform Admin\'s confirmation, for a build a finished job ran; it is never inferred', () => {
  expect(M).toContain("('pipeline', 'cycle.intended_reader_build', 'Delta controller: intended reader build'")
  expect(M).toContain("'text', to_jsonb(''::text), null, null, 'build'")   // nothing confirmed by the migration
  expect(M.replace(/^--.*$/gm, '')).not.toContain('d1e088d9900c')       // named only in the header, as a candidate
  const c = fn('security.reader_build_confirm_v1')
  expect(c).toContain("if current_user <> 'postgres' and coalesce(security.current_role_rank(), 0) < 5 then")
  expect(c).not.toContain("'service_role'")
  expect(c).toContain("from pipeline.reader_jobs j where j.reader_build = p_build and j.state = 'done';")
  expect(c).toContain("raise exception 'INVALID_INPUT: no finished reader job ran build %; run a canary on it first'")
  expect(c).toContain("p_build !~ '^[0-9a-f]{12}$'")
  const i = fn('security.reader_build_intended_v1')
  expect(i).not.toContain('reader_jobs')                                    // never read from the jobs
  expect(i).toContain("'setting_differs_from_confirmation'")
  expect(i).toContain("'none_confirmed'")
})

test('(2) a new qualification gains reader_build, settings_sha256, bound_at and version_tested; older ones are not rewritten', () => {
  const t = fn('security.mapping_qualification_bind_trg_v1')
  expect(t).toContain("jsonb_build_object('reader_build', j.reader_build, 'settings_sha256', j.settings_sha256, 'bound_at', now(),")
  expect(t).toContain("'version_tested', (new.qualification #>> '{against_pilot,version_tested}')::int)")
  expect(t).toContain('new.qualification := new.qualification ||')       // additive
  expect(t).toContain("if j.reader_build is null or j.reader_build !~ '^[0-9a-f]{12}$' then return new; end if;")
  expect(M).toContain('create or replace trigger mapping_qualification_bind before insert on pipeline.uni_adapter_mapping_versions')
  expect(M).not.toMatch(/update pipeline\.uni_adapter_mapping_versions/)
  expect(M).toContain("else 'not bound to a build' end binding")
})

test('(3) C23 evidence: one read-only view per criterion, read-back on both consumers, the guard kept apart', () => {
  for (const v of ['mdg_cycle_c23_receipts_v1', 'mdg_cycle_c23_sources_v1', 'mdg_cycle_c23_refresh_v1', 'mdg_cycle_admitted_rows_v1', 'mapping_qualification_binding_v1'])
    expect(M).toContain(`create view pipeline.${v} with (security_invoker = true) as`)
  // C23 (a) reads the merged s1618 receipt view itself (one rule, as s1619 judges it); a job id with no receipt row is incomplete
  expect(M).toContain("if to_regclass('pipeline.reader_job_receipts_v1') is null then raise exception 's1623 pre-check: s1618 (reader_job_receipts_v1) is not applied'; end if;")
  expect(M).toContain('from cj left join pipeline.reader_job_receipts_v1 r on r.job_id = cj.job_id left join pipeline.reader_jobs j on j.id = cj.job_id;')
  expect(M).toContain('coalesce(r.complete, false) complete')
  expect(M).toContain('coalesce(r.results_unfenced, 0) results_unfenced, r.claim_refused,')
  expect(M).toContain("where i.status = 'ok' and i.receipt = 'result')")
  expect(M).not.toContain('to_jsonb(i)')
  expect(M).toContain('and s.recorded_at >= cy.started_at')
  expect(M).toContain("r.projection_contract = 'courses'")
  expect(M).toContain('r.acknowledged_at is not null acknowledged')
  const rb = fn('security.mdg_cycle_c23_readback_v1')
  expect(rb).toContain("case r.domain when 'fees' then security.fee_readback_v2(r.row_id) else security.intake_readback_v1(r.row_id) end")
  expect(rb).toContain("security.pipeline_num_v1('cycle.evidence_readback_max', 2000)")
  const e = fn('security.mdg_cycle_c23_evidence_v1')
  for (const k of ["'receipts', a", "'sources', b", "'refresh', c", "'readback', d"]) expect(e).toContain(k)
  expect(e).not.toContain('guard')
  expect(e).toContain("and coalesce((d->>'pass')::boolean, false) and cy.state in ('admitted', 'ended');")
  expect(e).toContain("'controller', jsonb_build_object('c23', cy.report->'c23', 'stop', cy.report->>'stop'),")   // s1619's own verdict, side by side
  expect(e).toContain("(cy.report->'c23'->>'passed')::boolean is not distinct from v_all end);")
  const g = fn('security.mdg_cycle_guard_evidence_v1')
  expect(g).toContain("'pinned_to_intended', v_build is not null and v_build is not distinct from (v_ib->>'build')")
  expect(g).not.toContain('c23_evidence')
})

test('(4) the pack: five proposed mappings, UTS held out, readiness blockers, bounded regression only recommended', () => {
  for (const [id, v] of [['982fb12f-41ed-4358-9d1b-d7422b3089dd', 2], ['68022bdf-43e8-44b3-ac14-e9eed9f71e83', 5], ['e47a940d-186f-4a17-bb22-2b794b73248c', 3],
                         ['de2201a1-69ee-40ff-b6aa-0e54e535e6c0', 4], ['fbe38fea-5f2c-4946-9097-1de27ea0940f', 1]])
    expect(M).toMatch(new RegExp(`\\('${id}'::uuid, ${v}, true, '`))
  expect(M).toContain("('9d22a19e-c3f7-4012-b738-17bc0b481e7f'::uuid, 5, false,")
  expect(M).toContain("raise exception 's1623 post-check: cycle-a needs its six proposal rows")
  const r = fn('security.mdg_mapping_readiness_v1')
  for (const b of ["'not bound to a build'", "'no intended build confirmed'", "', not the intended build '", "'modules not active at v'"]) expect(r).toContain(b)
  const p = fn('security.mdg_cycle_a_evidence_pack_v1')
  expect(p).toContain("'Recommended, not a C23 criterion:")
  expect(p).toContain("encode(extensions.digest(convert_to(v::text, 'UTF8'), 'sha256'), 'hex')")
})

test('settings, grants and housekeeping', () => {
  for (const k of ['cycle.evidence_readback_max', 'cycle.evidence_detail_max']) expect(M).toContain(`('pipeline', '${k}', `)
  for (const t of ['reader_build_confirmations', 'mdg_cycle_proposals', 'mdg_evidence_packs']) {
    expect(M).toContain(`comment on table pipeline.${t} is '`)
    expect(M).toContain(`alter table pipeline.${t} enable row level security;`)
  }
  expect(M).toMatch(/^-- Replaces: nothing\.$/m)
  expect(M).toMatch(/^-- Retires: nothing\.$/m)
  expect(M).not.toMatch(/cron\.schedule/)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(M).toContain("execute format('revoke all on function %s from public, anon, authenticated', f);")
})

test('the integration fixture runs in one rolled-back transaction and proves each part', () => {
  expect(T.trim().endsWith("do $done$ begin raise exception 'CF-DBTEST-PASSED s1623 (T1 pin, T2 binding, T3 readiness, T4 C23, guard and pack)'; end $done$;")).toBe(true)
  for (const t of ['T1.2', 'T1.3', 'T1.6', 'T1.7', 'T1.8', 'T2.1', 'T2.3', 'T2.4', 'T3.3', 'T3.4', 'T4.3', 'T4.5', 'T4.7', 'T4.9', 'T4.11']) expect(T).toContain(`'${t} `)
  expect(T).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
  expect(R).toContain("if ! grep -q \"raise exception 'CF-DBTEST-PASSED\" \"$t\"; then")
  expect(R).toContain('printf "\\nrollback;\\n"')
  expect(W).toContain('workflow_dispatch:')
  expect(W).not.toMatch(/^\s*(push|pull_request):/m)
  expect(W).toContain('scripts/ci/load-gate.sh rehearsal')
})
