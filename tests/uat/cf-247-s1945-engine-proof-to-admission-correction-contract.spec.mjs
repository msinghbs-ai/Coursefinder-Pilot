// Guards: Engine-ProofToAdmission-Correction (Platform Admin named approval, 13 Dec 2026 19:54, PC-OD3-20261213-04): a proof settles only on its own disposition (page, course and, for an intake, its ordinal) and never takes another position's receipt; jobs with an open page-proof claim are not offered and their proofs wait for the claim to close; each field with ready proofs gets a slot each run (rotating order) before spare slots; new proofs first, backfill in spare slots; untouched proofs return on a partial pass and otherwise take their earlier judgement with an explicit reason; no D74 build-key move, no new schedule or writer
// CF-247 s1945. supabase/migrations/20261217010000_cf247_s1945_engine_proof_to_admission_correction.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261217010000_cf247_s1945_engine_proof_to_admission_correction.sql', 'utf8')
const tick = s.slice(s.indexOf('create or replace function security.admit_ready_tick_v1()'), s.indexOf('$f$;', s.indexOf('create or replace function security.admit_ready_tick_v1()')))

test('the bodies it replaces are md5-checked, and the D74 build key does not move', () => {
  expect(s).toMatch(/s1945: security\.admit_ready_tick_v1 is not the reviewed body/)
  expect(s).toMatch(/s1945: security\.proof_admission_measures_v1 is not the reviewed body/)
  expect(s).toMatch(/if v is distinct from '[0-9a-f]{32}' then raise exception/)
  expect(s).not.toMatch(/create\s+or\s+replace\s+function\s+security\.d74_/i)
  expect(s).toContain("s1945: the D74 build key moved")
})

test('exact settlement: own page, course and ordinal; no receipt-first ranking across positions', () => {
  expect(tick).toContain("and (i.field <> 'intakes' or i.ordinal is null or d.row_number = i.ordinal)")
  expect(tick).toContain('and (i.course_id is null or d.course_id = i.course_id)')
  expect(tick).toContain("'SETTLEMENT_AMBIGUOUS'")
  expect(tick).not.toContain('(d.receipt_id is not null) desc')
  expect(tick).toContain('receipt_ids = case')
  expect(tick).toContain("settled_by = 'own_disposition'")
})

test('readiness first: an open page-proof claim keeps a job out of the slots, and its proofs wake when the claim closes', () => {
  expect(tick).toContain("k.state = 'claimed'")
  expect(tick).toContain("update pipeline.admit_ready_items i set state = 'waiting_proof', reason = 'PROOF_CHECKPOINT_PENDING'")
  expect(tick).toContain("'PROOF_NOT_READY_AFTER_RETRIES'")
})

test('field fairness and new before historical', () => {
  expect(tick).toContain("(array['fees', 'english', 'intakes'])[(v_run % 3)::int + 1:3]")
  expect(tick).toContain('select distinct on (ok.field) ok.*')
  expect(tick).toContain('(ok.fresh > 0 and ok.lacking > 0) desc')
  expect(tick).toContain('order by (ok.fresh = 0) desc, ok.oldest')
  expect(tick).toContain('continue; end if;  -- the next field is served instead')
})

test('unfinished proofs: continuation on a partial pass, otherwise the earlier judgement with a reason', () => {
  expect(tick).toContain("v_partial := r ? 'batch'")
  expect(tick).toContain("'CONTINUES_NEXT_RUN'")
  expect(tick).toContain("'CONTINUATION_LIMIT'")
  expect(tick).toContain("settled_by = 'prior_judgement'")
  expect(tick).toContain("coalesce(p.reason, 'NO_ROW_OFFERED')")
  expect(s).toContain("'admit.ready_max_continuations'")
})

test('existing tracking rows are audited without any catalogue write; housekeeping; nothing dropped', () => {
  expect(s).toContain("'SETTLEMENT_CORRECTED'")
  expect(s).toContain("settled_by = 'audit'")
  const outside = s.replace(/\$f\$[\s\S]*?\$f\$/g, '')
  expect(outside).not.toMatch(/update\s+catalogue\./i)
  expect(s).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\.edu\.au|https?:\/\//i)
  expect(s).not.toMatch(/cron\.schedule|insert\s+into\s+pipeline\.rollup_targets/i)
})
