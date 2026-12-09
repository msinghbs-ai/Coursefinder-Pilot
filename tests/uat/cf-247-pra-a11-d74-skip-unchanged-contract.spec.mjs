// Guards: CF-247 PR-A A11 (COORD-20261209-022; PR-A approved by name 9 Dec 2026 17:45): D74 does not judge a stored row again while its judgement key (document, quote, course rows, official links, reader rules, calendar decision) is unchanged, until the setting d74.rejudge_unchanged_after_hours passes; a pending official-link re-check is still judged at once.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261214005000_cf247_pra_a11_d74_skip_unchanged_rows.sql', 'utf8')
const batches = ['d74_fee_batch_v1', 'd74_english_batch_v1', 'd74_english_test_batch_v1', 'd74_intake_batch_v1']

test('all four batches skip an unchanged row, and keep judging a pending official-link re-check first', () => {
  for (const b of batches) expect(migration).toContain(`'security.${b}(uuid,uuid,integer,integer)'`)
  const edits = migration.match(/or not security\.d74_row_unchanged_v1\([^)]*\) and not exists ?\(/g) || []
  expect(edits).toHaveLength(4)
  for (const f of ["'fees'", "'english'", "'intakes'"]) expect(migration).toContain(`or not security.d74_row_unchanged_v1(p_provider,${f},p_year`)
  expect(migration).toContain('raise exception \'A11: the edit point of % is not found exactly once\'')
})

test('the judgement key names every input that can change a verdict', () => {
  const key = migration.slice(migration.indexOf('create or replace function security.d74_judgement_key_v1'), migration.indexOf('create or replace function security.d74_row_unchanged_v1'))
  expect(key).toContain('from pipeline.evidence_artifacts e where e.id=p_evidence')
  expect(key).toContain("md5(coalesce(p_quote,''))")
  expect(key).toContain('security.d74_course_field_state_v1(p_course,p_field,p_year)')
  expect(key).toContain('security.d74_official_link_revision_v1(l.id,l.evidence_id)')
  expect(key).toContain("from pipeline.reader_rules r where r.field in (p_field,'all')")
  expect(key).toContain('from pipeline.calendar_qualify_decisions c where c.provider_id=p_provider')
})

test('the re-judge time is a pipeline setting with label, range, unit and used_by; no number decides it in code', () => {
  expect(migration).toContain("'pipeline','d74.rejudge_unchanged_after_hours'")
  expect(migration).toContain("security.pipeline_num_v1('d74.rejudge_unchanged_after_hours',24)")
  expect(migration).toMatch(/'number','24'::jsonb,1,720,'hours','D74'/)
})

test('judgements are written by the disposition trigger after the batch writes; nothing is dropped, deleted or scheduled', () => {
  expect(migration).toContain('create trigger d74_row_judgement_tg after insert on pipeline.d74_row_dispositions')
  expect(migration).toContain('comment on table pipeline.d74_row_judgements')
  expect(migration).not.toMatch(/\bdrop\s+(function|table|trigger)\b/i)
  expect(migration).not.toMatch(/\bdelete\s+from\b/i)
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
