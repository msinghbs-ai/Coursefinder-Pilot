// Guards: CF-247 PR L "D74 checkpointed proofs" (approved by name by the Platform Admin 10 Dec 2026 19:24 AEDT, relay 2466): a D74 page proof is made in claimed chunks that are stored per page (job, kind, year, page copy, inputs key) and resumed, never as one whole-job query; a chunk cut off too often parks its job (PROOF_TIMEOUT_PARKED, one alert); the batches read the stored proofs with their pick and disposition logic unchanged; the English block rules are read once per call; telemetry per run; no proof rule or outcome changes; no catalogue value in code.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261214210000_cf247_d74_checkpointed_proofs.sql', 'utf8')
const fn = (name) => m.slice(m.indexOf(`create or replace function ${name}(`), m.indexOf(`comment on function ${name}(`))

test('approved by name; guarded in-place edits; housekeeping; no catalogue value; nothing dropped', () => {
  expect(m).toContain('APPROVED BY NAME: Platform Admin, 10 Dec 2026 19:24 AEDT')
  for (const md5 of ['2291c74cc253b27ad48b1d25d0c9b63a', 'd94f7f901fb0329ff4409d9ef159b0dd', '1fd9897f681d722e00d4284c2285a6c2', 'c529b65dc14fb11e5f3bd0fea3ef45f3',
    '5b7ede12d7c51deaa8aa33acb5eb66bf', 'fe6711117170fddd6ad555473958bb38', '9d0077f3185135a589233adb9a08cce8', '89f27656ab3da205a53888eae01f5e66',
    '1a505b517ac629befc36fdef1b9f7c7c']) expect(m).toContain(`'md5', '${md5}'`)
  expect(m).toContain("<> '6cc7009ab73af8877bed094229c67c06' then")
  expect(m).toContain("if v_n <> 1 then raise exception 'PR L: an edit of % is found % times, not once'")
  expect(m).toMatch(/^-- Replaces: security\.d74_course_pages_v1 \(page scope\)/m)
  expect(m).toMatch(/^-- Retires: nothing$/m)
  for (const t of ['d74_proof_checkpoints', 'd74_proof_claims', 'd74_proof_parks', 'd74_proof_runs']) expect(m).toContain(`comment on table pipeline.${t} is`)
  expect(m).toContain("values ('d74-proof-chunks', 'select security.d74_proof_prove_v1()', md5('select security.d74_proof_prove_v1()'), '* * * * *', 'A', 7,")
  expect(m).toContain("insert into pipeline.automation_catalogue(jobname, area, sort, label, description, control_rank, batch_editable)\nvalues ('d74-proof-chunks'")
  expect(m).not.toMatch(/\b(drop|delete|truncate)\s+(table|function|from|index)\b/i)
  expect(m).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b/i)
})

test('page scope: one filter in d74_course_pages_v1, unset means every page', () => {
  expect(m).toContain("hosts, nullif(current_setting('cf.d74_proof_pages', true), '') pages) scope")
  expect(m).toContain("and (scope.pages is null or e.id = any (string_to_array(scope.pages, ',')::uuid[]))")
  const s = fn('security.d74_proof_scoped_rows_v1')
  expect(s).toContain("perform set_config('cf.d74_proof_pages', coalesce(array_to_string(p_pages, ','), ''), true);")
  for (const p of ['d74_fee_proofs_v2', 'd74_english_proofs_v2', 'd74_english_test_proofs_v1', 'd74_intake_proofs_v1']) expect(s).toContain(`from security.${p}(p_provider, p_job, p_year) v group by v.evidence_id`)
  expect(s).toContain("perform set_config('cf.d74_proof_pages', '', true);")
})

test('claim then prove: settings, cut-off runs counted, poison chunk isolated then parked with one alert', () => {
  const c = fn('security.d74_proof_claim_v1')
  expect(c).toContain("security.pipeline_num_v1('d74.proof_chunk_pages', 25)")
  expect(c).toContain("security.pipeline_num_v1('d74.proof_claims_per_job', 8)")
  expect(c).toContain("'state', 'held', 'reason', 'PROOF_TIMEOUT_PARKED'")
  expect(c).toContain("'state', 'busy', 'reason', 'PROOF_CHECKPOINT_PENDING'")
  const a = fn('security.d74_proof_account_v1')
  expect(a).toContain("select t.last_due_at into v_due from pipeline.rollup_targets t where t.target_code = 'd74-proof-chunks'")
  expect(a).toContain("and coalesce(k.last_attempt_at, '-infinity'::timestamptz) < v_due and (v_iso is null or k.id = v_iso);")
  expect(a).toContain("security.pipeline_num_v1('d74.proof_park_after_timeouts', 3)")
  expect(a).toContain("perform security.platform_alerts_add_v1(null, 'd74_proof_parked:' || c.field, 'raised', 'warning',")
  const p = fn('security.d74_proof_prove_v1')
  expect(p).toContain("1000 * security.pipeline_num_v1('d74.proof_call_seconds', 30)")
  expect(p).toContain('order by k.attempts desc, k.id limit case when v_iso then 1 end loop')
  expect(p).toContain("update pipeline.d74_proof_claims set seen_at = now() where state = 'claimed';")
  expect(p).toContain("insert into pipeline.d74_proof_runs(kind, claims, pages_proved, resumed_from, ms, ms_per_100_pages, detail)")
})

test('batches: guard claims first, picks read stored proofs, candidates path unchanged', () => {
  for (const f of ['english', 'fees', 'intakes']) {
    expect(m).toContain(`if security.d74_proof_source_v1(p_provider,p_job,'${f}',p_year) <> 'candidates' and not security.d74_proof_ready_v1(p_provider,p_job,'${f}',p_year) then\n    return security.d74_proof_claim_v1(p_provider,p_job,'${f}',p_year);`)
    expect(m).toContain(`return query select * from security.d74_proof_rows_${f}_v1(p_provider, p_job, p_year);`)
  }
  expect(m).toContain('select p.* from security.d74_english_test_proofs_ck_v1(p_provider, p_job, p_year) p')
  expect(fn('security.d74_proof_ready_v1')).toContain("security.pipeline_num_v1('d74.proof_checkpoint_max_age_minutes', 120)")
  expect(fn('security.d74_proof_checkpoint_v1')).toContain("security.d74_job_inputs_key_v1(p_provider, case when p_kind = 'english_tests' then 'english' else p_kind end, p_year, null)")
})

test('English block rules once per call; equivalence check is read-only', () => {
  expect(m).toContain("jsonb_build_array('security.ielts_named_block_v1(p_text text)', 'security.ielts_named_block_v2(p_text text, p_rules jsonb)')")
  expect(m).toContain("raise exception 'PR L: security.ielts_named_block_v2 still reads reader rules';")
  expect(m).toContain('select security.ielts_named_block_v2(p_text, security.ielts_block_rules_v1())')
  expect(m).toContain('security.ielts_named_block_v2(p.printed, (select security.ielts_block_rules_v1())) block from security.d74_course_pages_v1(p_provider,p_job) p')
  const e = fn('security.d74_proof_equivalence_v1')
  expect(e).not.toMatch(/\b(insert|update|delete)\s/i)
  expect(e).toContain("'equal', jsonb_array_length(v_diff) = 0")
})
