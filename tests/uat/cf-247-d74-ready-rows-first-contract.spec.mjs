// Guards: CF-247 PR O "Ready rows first" (approved by name by the Platform Admin 10 Dec 2026 21:13 AEDT, relay 2509): the D74 pickers order each university's jobs by the proved rows not yet written (PR L's stored page proofs) ahead of never-batched jobs; the intakes tick cutoff is a setting (G2); a validator size setting never voids the validator qualification (sizes left out of its md5; a real qualification run carries a qualified validator across the formula change); admission rules unchanged; no catalogue value in code.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261214230000_cf247_d74_ready_rows_first.sql', 'utf8')

test('approved by name; guarded edits; housekeeping; nothing dropped; no catalogue value', () => {
  expect(m).toContain('APPROVED BY NAME: Platform Admin, 10 Dec 2026 21:13 AEDT')
  for (const md5 of ['286c7abaad62eac21e273d78616c137a', 'ee5b2270a01aee7b266614b0c39bcd72', 'ac8ec319b82cc9f9fd9dc835c7f15357']) expect(m).toContain(`'md5', '${md5}'`)
  expect(m).toContain("<> '6c2991d10c85ad0867b3e65fff5cb9dd' then")
  expect(m).toMatch(/^-- Replaces: security\.d74_field_candidates_v1/m)
  expect(m).toMatch(/^-- Retires: nothing$/m)
  expect(m).not.toMatch(/\b(drop|delete|truncate)\s+(table|function|from|index)\b/i)
  expect(m).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b/i)
})

test('ready rows first in both pickers', () => {
  expect(m).toContain("x->>'reason' in ('ROW_VERIFIED', 'ROW_SUPERSEDES')")
  expect(m).toContain('security.d74_ready_rows_v1(pair.pid, u.jid, pair.fld, p_year, v_key) ready_rows')
  expect(m).toContain('order by ready desc, ready_rows desc, u.fin desc, u.jid')
  expect(m).toContain("security.d74_ready_rows_v1(uni.pid, u.jid, 'intakes', p_year, v_key) ready_rows,")
  expect(m).toContain('order by ready desc, ready_rows desc, last_job_batch_at nulls first, u.fin desc, u.jid')
})

test('intakes cutoff is a setting; validator sizes never void the qualification', () => {
  expect(m).toContain("make_interval(secs=>security.pipeline_num_v1('d74.intakes_tick_seconds',15))")
  expect(m).toContain("('pipeline', 'd74.intakes_tick_seconds', 'D74: intakes tick time'")
  expect(m).toContain("and coalesce(s.unit, '') not in ('receipts', 'share')")
  expect(m).toContain('if v_was and v_new is distinct from v_old then\n    perform security.pilot_write_validator_qualify_v1(null);')
  expect(m).toContain("raise exception 'PR O: the validator did not qualify under its new md5';")
})

test('fix: ready rows survive a re-key (newest stored proof of each page, any inputs key)', () => {
  const f = fs.readFileSync('supabase/migrations/20261214231000_cf247_d74_ready_rows_any_key.sql', 'utf8')
  expect(f).toContain("Under PR O's approval by name (Platform Admin, 10 Dec 2026 21:13 AEDT")
  expect(f).toContain("<> '33d3c7b6751af22b8bf75dd691bcc288' then")
  expect(f).toContain('select distinct on (c.evidence_id) c.evidence_id, c.proof_rows from pipeline.d74_proof_checkpoints c')
  expect(f).toContain('order by c.evidence_id, c.proved_at desc)')
  expect(f).not.toMatch(/inputs_key = p_key/)
  expect(f).toMatch(/^-- Retires: nothing$/m)
  expect(f).not.toMatch(/\b(drop|delete|truncate)\s+(table|function|from|index)\b/i)
})

test('rotation: universities rotate by their last attempt (batch or judgement)', () => {
  const f = fs.readFileSync('supabase/migrations/20261214232000_cf247_d74_rotation_by_attempt.sql', 'utf8')
  expect(f).toContain('APPROVED BY NAME: Platform Admin, 10 Dec 2026 22:22 AEDT')
  for (const md5 of ['28c3dd2321ec2145f320f601e321d272', 'ce47fdc5deb26c773b79e42c7e56d50f']) expect(f).toContain(`'md5', '${md5}'`)
  expect(f).toContain("(select max(j.last_judged_at) from pipeline.d74_job_judgements j where j.provider_id = p.id and j.field = f.fld and j.reporting_year = p_year)) last_batch_at")
  expect(f).toContain("(select max(j.last_judged_at) from pipeline.d74_job_judgements j where j.provider_id = p.id and j.field = 'intakes' and j.reporting_year = p_year)) last_batch_at")
  expect(f).toMatch(/^-- Retires: nothing$/m)
  expect(f).not.toMatch(/\b(drop|delete|truncate)\s+(table|function|from|index)\b/i)
})
