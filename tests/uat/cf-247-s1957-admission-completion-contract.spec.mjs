// Guards: UniPIM v7.4 Admission Completion (Platform Admin by name, 15 Dec 2026 02:11 AEDT): Engine-BuildKeyStableIdentity, Engine-TransientWriteRetry, Engine-RestoreMissingAdmitted and Engine-IntakePresenceByStart; existing values preserved; withdrawn or deleted values never restored; no platform-wide re-judging.
// CF-247 s1957. supabase/migrations/20261217160000_cf247_s1957_engine_admission_completion.sql. Behaviour is shown on the canonical local rebuild (admin evidence s1957) and the rolled-back live rehearsal; this spec holds the reviewed shape.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261217160000_cf247_s1957_engine_admission_completion.sql', 'utf8')
const fnBody = (name) => { const i = M.indexOf(`create or replace function ${name}(`); expect(i, name).toBeGreaterThan(-1); const j = M.indexOf('$fn$', i) + 4; return M.slice(j, M.indexOf('$fn$', j)) }

test('guarded forward migration: reviewed bodies, the build key unmoved, no drift, nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: security\.d74_build_key_v1/m)
  expect(M).toMatch(/^-- Retires: /m)
  expect(M).toContain("if v is distinct from 'cb011bd88c0c9d7cb66518d5915ce6ae' and v is distinct from '31ccb6466b359f578ca6d178d0321c76' then")
  for (const md5 of ['9bc8fd2d0d5a16c7767c65b1a806deb0', '59a0e4679de6f0335a544dd193831b88', 'f7f660de255192861a054edf79935f84', 'f6dca7db689dabbca2184e6ce6dbc658'])
    expect(M).toContain(`is distinct from '${md5}' then raise exception`)
  expect(M).toContain("raise exception 's1957: the D74 build key moved'")
  expect(M).toContain("raise exception 's1957: build drift after the declaration'")
  expect(M).toContain("raise exception 's1957: anchor % of % not found exactly once'")
  expect(M).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(M).not.toMatch(/delete\s+from\s+(catalogue|pipeline)\./i)
})

test('Engine-BuildKeyStableIdentity: the declared key, captured from the live key; the computed key kept as the fallback', () => {
  expect(fnBody('security.d74_build_key_v1')).toContain('select coalesce((select d.build_key from pipeline.d74_build_identity d where d.active), security.d74_build_computed_v1())')
  expect(fnBody('security.d74_build_computed_v1')).toContain("where n.nspname = 'security' and p.proname like 'd74\\_%'")
  expect(M).toContain("select current_setting('s1957.build_key'), security.d74_build_manifest_v1()")
  expect(fnBody('security.d74_build_declare_v1')).toContain("raise exception 'INVALID_INPUT: a reason is required'")
  expect(M).toContain('revoke all on function security.d74_build_declare_v1(text, boolean) from public, anon, authenticated, service_role;')
  expect(M).toContain('comment on table pipeline.d74_build_identity is')
})

test('Engine-TransientWriteRetry: transient SQLSTATEs only, bounded tries and a back-off from settings', () => {
  expect(fnBody('security.admit_write_transient_v1')).toContain("array['40001', '40P01', '55P03', '57014', '53300']")
  expect(fnBody('security.admit_write_transient_v1')).toMatch(/-- fixed: /)
  expect(fnBody('security.admit_transient_reason_v1')).toContain("security.pipeline_num_v1('admit.transient_retry_max', 3)")
  expect(M).toContain("'sqlstate', sqlstate);  -- s1957 Engine-TransientWriteRetry")
  expect(M).toContain("'WRITE_TRANSIENT_AFTER_RETRIES']::text[]")
  expect(M).toContain("reason = case when i.offers >= v_max_offers then 'WRITE_TRANSIENT_AFTER_RETRIES' else i.reason end")
  for (const k of ['admit.transient_retry_max', 'admit.transient_retry_backoff_seconds', 'admit.restore_max_offers', 'admit.restore_wake_per_run', 'admit.presence_wake_per_run'])
    expect(M).toContain(`('pipeline', '${k}', 'Admission: `)
})

test('Engine-RestoreMissingAdmitted: only the engine row superseded with nothing left; never a withdrawn, unverified or deleted value', () => {
  const r = fnBody('security.admit_fee_restorable_v1')
  expect(r).toContain("f.status = 'superseded'")
  expect(r).toContain("f.source_fee_key = upper(c.course_code) || ':d74:' || p_year")
  expect(r).toContain("f.status in ('inactive', 'unverified')")
  expect(r).toContain("e.last_event_ref like 'course\\_fees:DELETE:%'")
  expect(r).not.toMatch(/\b(update|insert into|delete from)\s+catalogue\./i)
  expect(M).toContain("and not (f.status='superseded' and security.admit_fee_restorable_v1(p.course_id,p_year))));")
  expect(M).toContain("reason = 'ADMITTED_VALUE_REMOVED'")
  expect(M).toContain("reason = 'RECEIPT_MISSING'")
  // NO_WRITER_ROW: measured on the writer's own proof source; offered once more
  expect(fnBody('security.admit_intake_writer_rows_v1')).toContain("if security.d74_proof_source_v1(p_provider, p_job, 'intakes', p_year) = 'candidates' then")
  expect(M).toContain('from security.admit_intake_writer_rows_v1(p_provider, p_job, p_year) p  -- s1957: the writer\'s own proof source')
  expect(M).toContain("where i.state = 'held' and i.reason = 'NO_WRITER_ROW' and (i.settle_detail->>'row_recheck') is null")
  expect(M).toContain("< security.pipeline_num_v1('admit.restore_max_offers', 2)::integer")
})

test('Engine-IntakePresenceByStart: same start held means filled; an additional dated intake is written; a calendar default never adds', () => {
  const h = fnBody('security.admit_intake_held_v1')
  expect(h).toContain('i.start_date = p_start')
  expect(h).toContain("date_trunc('month', i.start_date) = date_trunc('month', p_start)")
  expect(M).toContain('security.admit_intake_held_v1(r.course_id,p_year,r.campus_id,r.intake_label,r.start_date) filled_after_fence')
  expect(M).toContain('and not security.admit_intake_calendar_row_v1(p_provider,p_year,item.start_date,item.quote) then disposition:=\'ROW_VERIFIED\'; end if;')
  expect(M).toContain('and not security.admit_key_missing_v1(i.course_id, i.field, i.reporting_year, i.source, i.source_row_id)')
  expect(M).toContain("coalesce((i.settle_detail->>'presence_offers')::integer, 0) < 1")
  // the page-proof functions are not changed (proof keys stay)
  expect(M).not.toMatch(/create or replace function security\.(d74_intake_on_filled_v1|d74_intake_proofs|d74_proof_)/)
  expect(M).not.toMatch(/s1957_edit\('security\.(d74_intake_on_filled_v1|d74_intake_proofs|d74_proof_)/)
})
