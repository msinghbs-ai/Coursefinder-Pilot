// Guards: CF-247 PR N "Write once proved" (approved by name by the Platform Admin 10 Dec 2026 19:35 AEDT, relay 2476): one proof per page (container rows for the pages the container proved by PR J's own conditions, the database proof only for the others, never both); no prior-batch gate: a pending read-back or consumer check never holds the next write; a university's writes stop only by its invalid share in a window (the existing d74.intake_max_invalid_pct test) or the existing row holds; a job's batches are written back to back within the tick's time; write telemetry per tick; admission rules unchanged; no catalogue value in code.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261214220000_cf247_d74_write_once_proved.sql', 'utf8')
const fn = (name) => m.slice(m.indexOf(`create or replace function ${name}(`), m.indexOf('$fn$;', m.indexOf(`create or replace function ${name}(`)))

test('approved by name; guarded edits; housekeeping; nothing dropped; no catalogue value', () => {
  expect(m).toContain('APPROVED BY NAME: Platform Admin, 10 Dec 2026 19:35 AEDT')
  for (const md5 of ['902ca19a4f8ae8f7dad0144c62c57ad3', 'e0234df23c2b2fa453329c0784a71f1f', '268c77f71eff2c59029e1adc5bc3e44e', '7ac730c8d4f4d22f990d7e34f26a6d46',
    'c62a9ac572d102be552b9046ca45d23c', '4c98437539ec313d112bbe79787ca7c1', '9f1db0472543dc7f29b86c0f52cc5d7c', '2356a3e4281325e0033cb44b76859623',
    '2b9077bfbcd8ce6d168008fe75869812', '0c167e28488eb8cbc6c1ce905e084eea', '8c2597f23478326da5e1a98b9a1aa5c0']) expect(m).toContain(`'md5', '${md5}'`)
  for (const md5 of ['bcd597667bd51a50917cfa82d1973e66', '4d62c4e94d37fe7c1e4cf611a513187a', '89a04584194c927c7b4c1f654070c2e0', 'a0f0f38f21ea72dff3a0993df9b4b0ca',
    '7911b62a35e6fdc4a00e3bd2b4a3a907', 'c80c3490ff566fe5b313bf55f24aa385']) expect(m).toContain(`, '${md5}')`)
  expect(m).toMatch(/^-- Replaces: security\.d74_english_batch_v1/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
  expect(m).toContain('comment on table pipeline.d74_write_runs is')
  expect(m).not.toMatch(/\b(drop|delete|truncate)\s+(table|function|from|index)\b/i)
  expect(m).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b/i)
})

test('no prior-batch gate: batches, pickers and promoter use the stop rule only', () => {
  for (const f of ['english', 'fees', 'intakes', 'deadline', 'duration']) {
    expect(m).toContain(`  if security.d74_write_stop_v1(p_provider,'${f}',p_year) is not null then\n    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'${f}',p_year));`)
  }
  expect(m).toContain("where security.d74_write_stop_v1(p.id, f.fld, p_year) is null) x")
  expect(m).toContain("where security.d74_write_stop_v1(p.id, 'intakes', p_year) is null) u")
  expect(m).toContain("and security.d74_write_stop_v1(p.id, f.field, p_year) is null")
  expect(m).toContain("where security.d74_write_stop_v1(x.provider_id, x.field, y) is null")
  expect(m).toContain("raise exception 'PR N: a D74 function still holds the prior-batch gate';")
  const s = fn('security.d74_write_stop_v1')
  expect(s).toContain("security.pipeline_num_v1('d74.write_stop_window_hours', 24)")
  expect(s).toContain("security.d74_batch_must_stop_v1(count(*)::integer, (count(*) filter (where o.st = 'invalid'))::integer) then 'INVALID_SHARE_STOP'")
  expect(s).not.toContain('consumer')
})

test('back to back within the tick; telemetry', () => {
  const b = fn('security.d74_job_batches_v1')
  expect(b).toContain("security.pipeline_num_v1('d74.batches_per_job_per_tick', 20)")
  expect(b).toContain("exit when not (r ? 'batch') or coalesce(r->>'state', '') not in ('done', 'awaiting_readback') or n >= v_max or clock_timestamp() >= p_cutoff;")
  expect(m).toContain('result:=security.d74_job_batches_v1(work.provider_id,work.job_id,work.field,reporting_year,batch_size,cutoff);')
  expect(m).toContain("result:=security.d74_job_batches_v1(candidate.provider_id,candidate.job_id,'intakes',reporting_year,")
  expect(m).toContain("perform security.d74_write_run_record_v1('d74-verified-fees-english',started,admissions);")
  expect(m).toContain("perform security.d74_write_run_record_v1('d74-verified-intakes',started,admissions);")
  expect(fn('security.d74_write_run_record_v1')).toContain('insert into pipeline.d74_write_runs(tick, started_at, ms, batches, rows_written, seconds_per_1000_rows, validator_lag_seconds, invalid_share_pct, stops, detail)')
})

test('one proof per page: container pages by J conditions, database for the rest, L covers only database pages', () => {
  const c = fn('security.d74_container_pages_v1')
  expect(c).toContain("if coalesce(security.toolset_setting('pipeline', 'd74.proof_source') #>> '{}', 'db') <> 'container' then return '{}'::uuid[]; end if;")
  expect(c).toContain('security.d74_proof_equivalence_clean_v1(p_field, v_build, v_cur)')
  expect(c).toContain("r.output -> 'd74_proof' ->> 'rules_sha' = v_cur")
  for (const f of ['english', 'fee', 'intake']) {
    const p = fn(`security.d74_${f}_proofs_pick_v1`)
    expect(p).toContain('where v.evidence_id = any (cp);')
    expect(p).toMatch(/where not \(v\.evidence_id = any \(cp\)\);\n  else/)
  }
  expect(fn('security.d74_proof_kind_pages_v1')).toContain("case when p_kind = 'english_tests' then '{}'::uuid[] else security.d74_container_pages_v1(p_provider, p_job, p_kind, p_year) end cp")
  expect(fn('security.d74_proof_ready_v1')).toContain('cross join lateral security.d74_proof_kind_pages_v1(p_provider, p_job, kd.kind, p_year) pg')
  expect(fn('security.d74_proof_prove_v1')).toContain('security.d74_proof_scoped_rows_v1(c.provider_id, c.job_id, c.reporting_year, v_kind, v_kpages)')
})
