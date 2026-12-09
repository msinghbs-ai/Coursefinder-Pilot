// Guards: v7.2 PR-A A12 (Platform Admin 9 Dec 2026 18:37; PR-A approved by name 17:45): job building reuses an identical earlier read (same stored bytes, item inputs and reader build, younger than the setting reader.reread_after_days) in a complete job whose receipt C23 counts, instead of reading again; the validator tick starts a run only when it is predicted to fit its time budget, without changing what is validated.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const R = fs.readFileSync('supabase/migrations/20261214011400_cf247_pra_a12_reader_reuse_identical_reads.sql', 'utf8')
const V = fs.readFileSync('supabase/migrations/20261214011500_cf247_pra_a12_validator_tick_bounded.sql', 'utf8')

test('reader: the item identity is the stored bytes, route, reader version, route options and the item own mapping and context', () => {
  expect(R).toContain("(v_settings - 'mappings' - 'ctx_by_evidence' - 'summary_by_evidence')")
  expect(R).toContain("'a12_mapping', coalesce(v_settings->'mappings'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text), v_settings->'mapping')")
  expect(R).toContain("'a12_ctx', v_settings->'ctx_by_evidence'->(e.id::text), 'a12_summary', v_settings->'summary_by_evidence'->(e.id::text)")
  expect(R).toContain('create table if not exists pipeline.reader_item_inputs')
  expect(R).toContain('comment on table pipeline.reader_item_inputs')
})

test('reader: reuse needs a successful result of the same bytes and inputs from the current reader build, within the setting', () => {
  expect(R).toContain("v_days := security.pipeline_num_v1('reader.reread_after_days', 7);")
  expect(R).toContain("where j.route = p_route and j.slot <> '-' and nullif(j.reader_build, 'unknown') is not null and j.items_done > j.items_reused")
  expect(R).toContain('and pi.evidence_id = it.id and pi.route = p_route and pi.input_sha256 = it.input_sha and pi.evidence_sha256 = it.content_hash')
  expect(R).toContain('and r.evidence_sha256 = it.content_hash and r.reader_build = v_build')
  expect(R).toContain("and r.recorded_at >= now() - v_days * interval '1 day'")
  expect(R).toContain("where v_days > 0 and v_build is not null")
  expect(R).toMatch(/'pipeline','reader\.reread_after_days','Re-read an identical stored item after',[\s\S]*?'number','7'::jsonb,0,365,'days','Reader'/)
})

test('reader: only fresh items are dispatched; reused items get a complete job of their own (C23 receipt) and the caller its id', () => {
  expect(R).toContain('    if v_pass = 1 then  -- PR-A A12: only fresh items are sent to the reader')
  expect(R).toContain("'done', 'ondemand-submit', p_reason, 0, 0, v_build, now(), now());")
  expect(R).toContain("select v_job, d.x, p_route, v_inputs->(d.x::text)->>'prior_version', 'reused', 'ok', 'result'")
  expect(R).toContain("'read', coalesce(cardinality(v_fresh), 0), 'reused', coalesce(cardinality(v_reuse), 0), 'reuse_jobs', v_reuse_jobs")
  expect(R).toContain('    v_jobs := v_jobs || to_jsonb(v_job);')
  // all edits are applied to the text, then the function is replaced once
  expect(R).toContain('    v_def := replace(v_def, e.old_text, e.new_text);\n  end loop;\n  execute v_def;')
})

test('validator: the tick paces its runs by the longest run so far; the qualified validator set and the frozen consumers are untouched', () => {
  expect(V).toContain("if i > 1 and extract(epoch from (clock_timestamp() - v_t0)) + v_longest >= v_budget then v_stop := 'predicted_overrun'; exit; end if;")
  expect(V).toContain("v_longest := greatest(v_longest, extract(epoch from (clock_timestamp() - v_run_t0)));")
  expect(V).not.toMatch(/create or replace function security\.(pilot_write_validate_batch_v1|pilot_write_validate_v1|pilot_write_receipt_target_v1|fee_plausibility_row_v1|pilot_write_recover_v1)/)
  expect(V).not.toMatch(/'validator\.[a-z_]+'/)
  expect(V).not.toMatch(/create or replace function (public\.website_v2_|api\.|public\.zoho_)/)
})

test('live bodies are md5-checked; nothing dropped, deleted or scheduled', () => {
  expect(R).toContain("'02d97992c53b0f1c00d5bbe12b8ef7d8'")
  expect(V).toContain("'968c23b71783f9b048b7f6a69b1f32e2'")
  for (const m of [R, V]) {
    expect(m).toMatch(/^-- live md5 before: /m)
    expect(m).toMatch(/^-- Replaces: /m)
    expect(m).toMatch(/^-- Retires: /m)
    expect(m).not.toMatch(/\bdrop\s+(function|table|index)\b/i)
    expect(m).not.toMatch(/\bdelete\s+from\b/i)
    expect(m).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
  }
})
