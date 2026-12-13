// Guards: the gap controller selects work fairly (unseen, retry and a keyset recheck sweep by weight, provider turns and a per-pass cap), charges one read per read contract, records a page as queued only when a reader job holds it, and settles each read against its own job (stale callbacks, changed inputs, bounded retries), with no university value and no D74 build-key move (Engine-StoredEvidenceProgress, Platform Admin 13 Dec 2026: "Approve Engine-StoredEvidenceProgress for preparation and rehearsal")
// CF-247 s1939. supabase/migrations/20261216230000_cf247_s1939_stored_evidence_progress.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216230000_cf247_s1939_stored_evidence_progress.sql', 'utf8')
const tick = s.slice(s.indexOf('create or replace function security.gap_controller_tick_v2'), s.indexOf('-- the rollup target keeps calling v1'))
const settle = s.slice(s.indexOf('create or replace function security.gap_read_settle_v1'), s.indexOf('-- 5. The tick'))

test('the live tick it replaces is md5-checked and the rollup entry point is kept', () => {
  expect(s).toContain("'security.gap_controller_tick_v1()'::regprocedure) <> 'a8772364d9054bd19e37b384ac47cb08'")
  expect(s).toContain('return security.gap_controller_tick_v2(null, null, null);')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
})

test('selection serves every class by weight, rotates providers, caps a busy provider and walks a keyset cursor', () => {
  expect(tick).toContain("when st.course_id is null then 1 when st.fingerprint = 'retry' then 2 else 3 end cls")
  expect(tick).toContain('o.class_rank::numeric / case o.cls when 1 then v_w_unseen when 2 then v_w_retry else v_w_recheck end')
  expect(tick).toContain('o.cls = 3 or o.prov_rank <= v_cap')
  expect(tick).toContain('(o.provider_id, o.course_id, o.attribute) <= (v_cur_p, v_cur_c, v_cur_a)')
  expect(tick).toContain("insert into pipeline.gap_controller_cursor(name, provider_id, course_id, attribute, passes, updated_at) values ('recheck'")
  expect(tick).not.toMatch(/\boffset\b/i)
})

test('one read and one charge per read contract; queued only when a job holds the page', () => {
  expect(s).toContain('md5(jsonb_build_array(p_provider, p_evidence, p_sha, p_route, p_year, p_mapping_sha, p_build)::text)')
  expect(tick).toContain("elsif v_keys ? v_slot then")
  expect(tick).toContain('v_reads_left := v_reads_left - 1;')
  expect(tick).toContain("jsonb_build_object('planned', v_ev, 'receipt', v_key)")
  expect(tick).not.toContain("jsonb_build_object('queued', d->>'page_evidence_id')")
  expect(tick).toContain("case when v_state in ('attached', 'already_queued') then jsonb_build_object('queued', e, 'job', v_job)")
  expect(tick).toContain("security.read_needed_v1(e, 'fields_v1')")
})

test('settlement reads only the receipt\'s own job, supersedes moved inputs, backs off and parks with a reason, one block per receipt', () => {
  expect(settle).toContain('where it.job_id = rc.job_id and it.evidence_id = rc.evidence_id')
  expect(settle).toContain("'INPUT_CHANGED_IN_FLIGHT:'")
  expect(settle).toContain("security.pipeline_num_v1('gap.read_max_attempts', 3)")
  expect(settle).toContain("security.gap_read_failure_v1(rc.contract_key, 'failed_backoff', v_fail, v_max, v_backoff) = 'parked'")
  expect(tick).toContain("security.gap_read_failure_v1(v_key, v_state, v_reason, v_max, v_backoff)")
  expect(settle).toContain("order by r.last_checked_at, r.contract_key")
  expect(settle).toContain("g.executed->>'receipt' = rc.contract_key")
  expect(tick).toContain("v_slot := p.provider_id::text || '/' || v_ev::text")
  expect(tick).toContain("v_slot := s.provider_id || '/' || e::text")
  expect(tick).toContain("security.read_needed_v1(v_ev, 'fields_v1')")
  expect(tick).toContain("when 'skipped_filled' then 'skipped_unresolved'")
  expect(tick).toContain("PAGE_SKIP_DOES_NOT_PROVE_TARGET")
  expect(tick).toContain("set outcome = excluded.outcome")
  expect(settle).toContain('for update skip locked')
  expect(settle).toMatch(/exception when others then\s+v_n := jsonb_set\(v_n, '\{errors\}'/)
})

test('limits are settings (G2), new tables are documented, nothing dropped, no D74 function and no catalogue value', () => {
  for (const k of ['gap.share_unseen_pct', 'gap.share_retry_pct', 'gap.provider_cap_per_pass', 'gap.settle_per_run', 'gap.read_max_attempts', 'gap.read_backoff_minutes', 'gap.read_wait_hours']) {
    expect(s).toContain(`'${k}'`)
  }
  for (const t of ['gap_read_receipts', 'gap_read_targets', 'gap_controller_cursor']) {
    expect(s).toContain(`comment on table pipeline.${t} is`)
  }
  expect(s).not.toMatch(/function\s+security\.d74_/i)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
  expect(s).not.toMatch(/https?:\/\//)
  expect(s).not.toMatch(/\b[0-9]{6}[A-Z]\b/)  // no CRICOS code
})
